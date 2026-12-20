// rr6: replay Chrome's captured stencil-fill draw (B/D rrect clip, capture-test2-ds4 draw033) through XeMTL with the REAL Dawn MSL, real DS state,
// real buffers, then read the stencil back (stencil != 0) and compare with a CPU winding reference computed from the same vertex positions.
// usage: rr6 <drawdir> <vertex.metal> <kpos.metal> <fragment.metal> [cull(0/1/2) [winding(0=CW,1=CCW)]]
#import <Metal/Metal.h>
#import "xemtl_load.h"
static NSData *rd(NSString *p) { return [NSData dataWithContentsOfFile:p]; }
static NSString *src(const char *p) { NSData *d = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:p]]; NSString *s = [[NSString alloc] initWithData:d encoding:NSISOLatin1StringEncoding]; NSRange r = [s rangeOfString:@"}" options:NSBackwardsSearch]; return [s substringToIndex:r.location + 1]; }
int main(int argc, char **argv) { @autoreleasepool {
  NSString *dd = [NSString stringWithUTF8String:argv[1]]; NSError *e;
  id<MTLDevice> dev = xemtl_device(); id<MTLCommandQueue> q = [dev newCommandQueue];
  NSData *v1 = rd([dd stringByAppendingString:@"/v1.bin"]), *v2 = rd([dd stringByAppendingString:@"/v2.priv.bin"]), *v3 = rd([dd stringByAppendingString:@"/v3.bin"]), *vb30 = rd([dd stringByAppendingString:@"/vb30.bin"]), *ix = rd([dd stringByAppendingString:@"/index.priv.bin"]);
  if (!v1 || !v2 || !v3 || !vb30 || !ix) { puts("missing capture files"); return 2; }
  const int NIDX = getenv("NIDX") ? atoi(getenv("NIDX")) : 24, NINST = getenv("NINST") ? atoi(getenv("NINST")) : 10, BV = 528, BI = getenv("BI") ? atoi(getenv("BI")) : 138; const uint16_t *idx = ix.bytes;
  // 1) vertex positions via compute probe of the same vertex body
  id<MTLLibrary> kl = [dev newLibraryWithSource:src(argv[3]) options:nil error:&e]; if (!kl) { puts(e.description.UTF8String); return 2; }
  id<MTLComputePipelineState> kp = [dev newComputePipelineStateWithFunction:[kl newFunctionWithName:@"kpos"] error:&e]; if (!kp) { puts(e.description.UTF8String); return 2; }
  uint32_t ids[NIDX * NINST][2]; for (int i = 0; i < NINST; i++) for (int k = 0; k < NIDX; k++) { ids[i*NIDX+k][0] = idx[k] + BV; ids[i*NIDX+k][1] = BI + i; }
  id<MTLBuffer> bi = [dev newBufferWithBytes:ids length:sizeof ids options:0], bo = [dev newBufferWithLength:NIDX*NINST*16 options:0];
  id<MTLBuffer> b1 = [dev newBufferWithBytes:v1.bytes length:v1.length options:0], b2 = [dev newBufferWithBytes:v2.bytes length:v2.length options:0], b3 = [dev newBufferWithBytes:v3.bytes length:v3.length options:0];
  id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> c = [cb computeCommandEncoder]; [c setComputePipelineState:kp];
  [c setBuffer:b1 offset:0 atIndex:1]; [c setBuffer:b2 offset:0 atIndex:2]; [c setBuffer:b3 offset:0 atIndex:3]; [c setBytes:vb30.bytes length:vb30.length atIndex:30]; [c setBuffer:bo offset:0 atIndex:8]; [c setBuffer:bi offset:0 atIndex:9];
  [c dispatchThreads:MTLSizeMake(NIDX*NINST,1,1) threadsPerThreadgroup:MTLSizeMake(NIDX,1,1)]; [c endEncoding]; [cb commit]; [cb waitUntilCompleted]; if (cb.error) { puts(cb.error.description.UTF8String); return 2; }
  const float (*P)[4] = bo.contents; for (int k = 0; k < NIDX; k++) printf("inst0 idx %2d (id %d): %9.4f %9.4f %9.4f %9.4f\n", k, idx[k], P[k][0], P[k][1], P[k][2], P[k][3]);
  // 2) CPU reference: winding per pixel (viewport 2432x544 at origin), pixel centres; front = clockwise on screen
  const int W = getenv("VW") ? atoi(getenv("VW")) : 2432, H = getenv("VH") ? atoi(getenv("VH")) : 544, TW = getenv("TW") ? atoi(getenv("TW")) : 3072, TH = getenv("TH") ? atoi(getenv("TH")) : 1024; int cull = argc > 5 ? atoi(argv[5]) : 0, ccw = argc > 6 ? atoi(argv[6]) : 0;
  int8_t *ref = calloc(W*H, 1); int nfront = 0, nback = 0, ndeg = 0;
  for (int i = 0; i < NINST; i++) for (int t = 0; t < NIDX/3; t++) { float x[3], y[3]; for (int j = 0; j < 3; j++) { const float *p = P[i*NIDX+t*3+j]; x[j] = (p[0]/p[3]*0.5f+0.5f)*W; y[j] = (0.5f-p[1]/p[3]*0.5f)*H; }
    float area = (x[1]-x[0])*(y[2]-y[0]) - (x[2]-x[0])*(y[1]-y[0]); if (area == 0) { ndeg++; continue; } int clockwise = area > 0; int front = ccw ? !clockwise : clockwise; if (front) nfront++; else nback++;
    if (cull == 1 && !front) continue; if (cull == 2 && front) continue; int w = front ? 1 : -1;
    int x0 = fmaxf(0, floorf(fminf(x[0], fminf(x[1], x[2])))), x1 = fminf(W-1, ceilf(fmaxf(x[0], fmaxf(x[1], x[2])))), y0 = fmaxf(0, floorf(fminf(y[0], fminf(y[1], y[2])))), y1 = fminf(H-1, ceilf(fmaxf(y[0], fmaxf(y[1], y[2]))));
    for (int py = y0; py <= y1; py++) for (int px = x0; px <= x1; px++) { float cx = px+0.5f, cy = py+0.5f; float e0 = (cx-x[0])*(y[1]-y[0]) - (cy-y[0])*(x[1]-x[0]), e1 = (cx-x[1])*(y[2]-y[1]) - (cy-y[1])*(x[2]-x[1]), e2 = (cx-x[2])*(y[0]-y[2]) - (cy-y[2])*(x[0]-x[2]);
      if ((e0 >= 0 && e1 >= 0 && e2 >= 0) || (e0 <= 0 && e1 <= 0 && e2 <= 0)) ref[py*W+px] += w; } }
  int nz = 0; for (int i = 0; i < W*H; i++) if (ref[i]) nz++; printf("tris front %d back %d degenerate %d; CPU winding!=0 pixels %d\n", nfront, nback, ndeg, nz);
  int bx0 = W, by0 = H, bx1 = 0, by1 = 0; for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) if (ref[y*W+x]) { bx0 = MIN(bx0,x); bx1 = MAX(bx1,x); by0 = MIN(by0,y); by1 = MAX(by1,y); }
  // 3) GPU: fill pass + stencil readback
  id<MTLLibrary> vl = [dev newLibraryWithSource:src(argv[2]) options:nil error:&e]; if (!vl) { puts(e.description.UTF8String); return 2; }
  id<MTLLibrary> fl = [dev newLibraryWithSource:src(argv[4]) options:nil error:&e]; if (!fl) { puts(e.description.UTF8String); return 2; }
  MTLRenderPipelineDescriptor *pd = [MTLRenderPipelineDescriptor new]; pd.vertexFunction = [vl newFunctionWithName:@"dawn_entry_point"]; pd.fragmentFunction = [fl newFunctionWithName:@"dawn_entry_point"];
  pd.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm; pd.colorAttachments[0].writeMask = MTLColorWriteMaskNone; pd.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float_Stencil8; pd.stencilAttachmentPixelFormat = MTLPixelFormatDepth32Float_Stencil8;
  id<MTLRenderPipelineState> fillps = [dev newRenderPipelineStateWithDescriptor:pd error:&e]; if (!fillps) { puts(e.description.UTF8String); return 2; }
  NSString *rm = @"#include <metal_stdlib>\nusing namespace metal; vertex float4 rv(uint i[[vertex_id]]){ float2 p = float2((i<<1)&2, i&2); return float4(p*2-1, 0.5, 1); } fragment float4 rf(){ return float4(0,0,1,1); }";
  id<MTLLibrary> rl = [dev newLibraryWithSource:rm options:nil error:&e]; MTLRenderPipelineDescriptor *rd2 = [MTLRenderPipelineDescriptor new]; rd2.vertexFunction = [rl newFunctionWithName:@"rv"]; rd2.fragmentFunction = [rl newFunctionWithName:@"rf"];
  rd2.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm; rd2.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float_Stencil8; rd2.stencilAttachmentPixelFormat = MTLPixelFormatDepth32Float_Stencil8;
  id<MTLRenderPipelineState> rdps = [dev newRenderPipelineStateWithDescriptor:rd2 error:&e]; if (!rdps) { puts(e.description.UTF8String); return 2; }
  MTLDepthStencilDescriptor *dsd = [MTLDepthStencilDescriptor new]; dsd.depthCompareFunction = MTLCompareFunctionLessEqual; dsd.depthWriteEnabled = NO;
  MTLStencilDescriptor *sf = [MTLStencilDescriptor new], *sb = [MTLStencilDescriptor new]; sf.stencilCompareFunction = sb.stencilCompareFunction = MTLCompareFunctionAlways; sf.stencilFailureOperation = sb.stencilFailureOperation = MTLStencilOperationKeep; sf.depthFailureOperation = sb.depthFailureOperation = MTLStencilOperationKeep;
  sf.depthStencilPassOperation = MTLStencilOperationIncrementWrap; sb.depthStencilPassOperation = MTLStencilOperationDecrementWrap; sf.readMask = sb.readMask = sf.writeMask = sb.writeMask = 255; dsd.frontFaceStencil = sf; dsd.backFaceStencil = sb;
  id<MTLDepthStencilState> fillds = [dev newDepthStencilStateWithDescriptor:dsd];
  MTLDepthStencilDescriptor *d2 = [MTLDepthStencilDescriptor new]; MTLStencilDescriptor *s2 = [MTLStencilDescriptor new]; s2.stencilCompareFunction = MTLCompareFunctionNotEqual; s2.readMask = 255; s2.writeMask = 0; d2.frontFaceStencil = d2.backFaceStencil = s2; id<MTLDepthStencilState> rdds = [dev newDepthStencilStateWithDescriptor:d2];
  MTLTextureDescriptor *ct = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:TW height:TH mipmapped:NO]; ct.usage = MTLTextureUsageRenderTarget; ct.storageMode = MTLStorageModePrivate; id<MTLTexture> col = [dev newTextureWithDescriptor:ct];
  MTLTextureDescriptor *dt = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float_Stencil8 width:TW height:TH mipmapped:NO]; dt.usage = MTLTextureUsageRenderTarget; dt.storageMode = MTLStorageModePrivate; id<MTLTexture> dep = [dev newTextureWithDescriptor:dt];
  MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor]; rp.colorAttachments[0].texture = col; rp.colorAttachments[0].loadAction = MTLLoadActionClear; rp.colorAttachments[0].clearColor = MTLClearColorMake(1,1,1,1); rp.colorAttachments[0].storeAction = MTLStoreActionStore;
  rp.depthAttachment.texture = dep; rp.depthAttachment.loadAction = MTLLoadActionClear; rp.depthAttachment.clearDepth = 1; rp.depthAttachment.storeAction = MTLStoreActionStore; rp.stencilAttachment.texture = dep; rp.stencilAttachment.loadAction = MTLLoadActionClear; rp.stencilAttachment.clearStencil = 0; rp.stencilAttachment.storeAction = MTLStoreActionStore;
  id<MTLBuffer> idb = [dev newBufferWithBytes:ix.bytes length:ix.length options:0], out = [dev newBufferWithLength:TW*TH*4 options:MTLResourceStorageModeShared];
  cb = [q commandBuffer]; id<MTLRenderCommandEncoder> r = [cb renderCommandEncoderWithDescriptor:rp]; [r setRenderPipelineState:fillps]; [r setDepthStencilState:fillds]; if (!getenv("NOREF")) [r setStencilReferenceValue:0];
  [r setViewport:(MTLViewport){0,0,W,H,0,1}]; [r setScissorRect:(MTLScissorRect){0,0,W,H}]; [r setCullMode:cull == 1 ? MTLCullModeFront : cull == 2 ? MTLCullModeBack : MTLCullModeNone]; // cull arg: 1 = cull front faces, 2 = cull back faces
  if (ccw) [r setFrontFacingWinding:MTLWindingCounterClockwise];
  [r setVertexBuffer:b1 offset:0 atIndex:1]; [r setVertexBuffer:b2 offset:0 atIndex:2]; [r setVertexBuffer:b3 offset:0 atIndex:3]; [r setVertexBytes:vb30.bytes length:vb30.length atIndex:30];
  [r drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:NIDX indexType:MTLIndexTypeUInt16 indexBuffer:idb indexBufferOffset:0 instanceCount:NINST baseVertex:BV baseInstance:BI];
  if (getenv("COVER")) { // cover: Equal ref 0, fail=Zero, pass=Keep, depth write LessEqual z=0.3 colour off; then image quad z=0.5 LessEqual, stencil off
    MTLDepthStencilDescriptor *dc = [MTLDepthStencilDescriptor new]; dc.depthCompareFunction = MTLCompareFunctionLessEqual; dc.depthWriteEnabled = YES; MTLStencilDescriptor *sc = [MTLStencilDescriptor new]; sc.stencilCompareFunction = getenv("REFV") ? MTLCompareFunctionEqual : MTLCompareFunctionEqual; sc.stencilFailureOperation = MTLStencilOperationZero; sc.depthFailureOperation = MTLStencilOperationKeep; sc.depthStencilPassOperation = MTLStencilOperationKeep; sc.readMask = sc.writeMask = 255; dc.frontFaceStencil = dc.backFaceStencil = sc;
    MTLDepthStencilDescriptor *di = [MTLDepthStencilDescriptor new]; di.depthCompareFunction = MTLCompareFunctionLessEqual; di.depthWriteEnabled = YES; if (getenv("CONTENT")) { MTLStencilDescriptor *si = [MTLStencilDescriptor new]; si.stencilCompareFunction = MTLCompareFunctionNotEqual; si.stencilFailureOperation = MTLStencilOperationKeep; si.depthFailureOperation = MTLStencilOperationZero; si.depthStencilPassOperation = MTLStencilOperationZero; si.readMask = si.writeMask = 255; di.frontFaceStencil = di.backFaceStencil = si; }
    NSString *qm = @"#include <metal_stdlib>\nusing namespace metal; struct B{float4 b; float z;}; vertex float4 qv(uint i[[vertex_id]], constant B&p[[buffer(0)]]){ float2 u = float2(i&1, i>>1); float2 xy = mix(p.b.xy, p.b.zw, u); return float4(xy, p.z, 1);} fragment float4 qf(){ return float4(0,0,1,1);}";
    id<MTLLibrary> ql = [dev newLibraryWithSource:qm options:nil error:&e]; MTLRenderPipelineDescriptor *qd = [MTLRenderPipelineDescriptor new]; qd.vertexFunction = [ql newFunctionWithName:@"qv"]; qd.fragmentFunction = [ql newFunctionWithName:@"qf"]; qd.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm; qd.depthAttachmentPixelFormat = qd.stencilAttachmentPixelFormat = MTLPixelFormatDepth32Float_Stencil8;
    id<MTLRenderPipelineState> qcov = [dev newRenderPipelineStateWithDescriptor:qd error:&e]; qd.colorAttachments[0].writeMask = MTLColorWriteMaskNone; id<MTLRenderPipelineState> qnocol = [dev newRenderPipelineStateWithDescriptor:qd error:&e]; // qnocol: colour masked
    // cover bbox (+20px) in NDC; image bbox +40px
    float cb[2][5]; for (int k = 0; k < 2; k++) { float m = 20; cb[k][0] = ((bx0-m)/W)*2-1; cb[k][1] = 1-((by1+m)/H)*2; cb[k][2] = ((bx1+m)/W)*2-1; cb[k][3] = 1-((by0-m)/H)*2; cb[k][4] = k ? (getenv("ZI") ? atof(getenv("ZI")) : 0.5f) : (getenv("ZC") ? atof(getenv("ZC")) : 0.3f); }
    id<MTLDepthStencilState> dcs = [dev newDepthStencilStateWithDescriptor:dc]; const char *rm_ = getenv("REFMODE"); int rv = getenv("REFV") ? atoi(getenv("REFV")) : 0;
    [r setRenderPipelineState:qnocol];
    if (rm_ && !strcmp(rm_, "before")) { [r setStencilReferenceValue:rv]; [r setDepthStencilState:dcs]; }
    else if (rm_ && !strcmp(rm_, "after")) { [r setDepthStencilState:dcs]; [r setStencilReferenceValue:rv]; }
    else if (rm_ && !strcmp(rm_, "fb")) { [r setDepthStencilState:dcs]; [r setStencilFrontReferenceValue:rv backReferenceValue:rv]; }
    else if (rm_ && !strcmp(rm_, "none")) { [r setDepthStencilState:dcs]; }
    else { [r setDepthStencilState:dcs]; [r setStencilReferenceValue:0]; } if (!getenv("CONTENT")) { [r setVertexBytes:cb[0] length:20 atIndex:0]; [r drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4]; }
    [r setRenderPipelineState:qcov]; [r setDepthStencilState:[dev newDepthStencilStateWithDescriptor:di]]; [r setStencilReferenceValue:0]; [r setVertexBytes:cb[1] length:20 atIndex:0]; [r drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4]; [r endEncoding]; goto done;
  }
  [r setRenderPipelineState:rdps]; [r setDepthStencilState:rdds]; if (!getenv("NOREF")) [r setStencilReferenceValue:0]; [r setCullMode:MTLCullModeNone]; [r drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [r endEncoding];
  done:;
  id<MTLBlitCommandEncoder> bl = [cb blitCommandEncoder]; [bl copyFromTexture:col sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(TW,TH,1) toBuffer:out destinationOffset:0 destinationBytesPerRow:TW*4 destinationBytesPerImage:TW*TH*4]; [bl endEncoding];
  [cb commit]; [cb waitUntilCompleted]; if (cb.error) { puts(cb.error.description.UTF8String); return 2; }
  const uint8_t *px = out.contents; int gz = 0, mism = 0, shown = 0; // blue-red channel: BGRA, painted = (255,0,0) in B? clear white, paint blue => R=0
  for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) { int g = px[(y*TW+x)*4+2] == 0; int rf = ref[y*W+x] != 0; gz += g; if (g != rf) { mism++; if (shown++ < 8) printf("  mismatch (%d,%d) gpu %d cpu %d (winding %d)\n", x, y, g, rf, ref[y*W+x]); } }
  printf("GPU stencil!=0 pixels %d  CPU %d  mismatches %d\n", gz, nz, mism);
  printf("CPU bbox %d,%d..%d,%d\n", bx0, by0, bx1, by1);
  if (nz) { int sx = MAX(1,(bx1-bx0)/70), sy = MAX(1,(by1-by0)/28); for (int y = by0; y <= by1; y += sy) { for (int x = bx0; x <= bx1; x += sx) { int g = px[(y*TW+x)*4+2] == 0, rf = ref[y*W+x] != 0; putchar(g && rf ? '#' : g ? 'G' : rf ? 'c' : '.'); } putchar('\n'); } puts("# both, G gpu only, c cpu only"); }
}}
