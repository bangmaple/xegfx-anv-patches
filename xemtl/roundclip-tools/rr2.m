// rr2: one draw, 128x128: Graphite-style analytic RRect: per-draw data in a device SSBO indexed by a flat uint varying,
// noperspective varying, sign()/all()/any() corner logic. Expect a circle (r=40 rrect of 80x80).
#import <Metal/Metal.h>
#import "xemtl_load.h"
static const char *S = "#include <metal_stdlib>\nusing namespace metal;\n"
"struct D { float4 a; float4 b; float4 c; };\n"
"struct VO { float4 p [[position]]; uint idx [[flat]]; float2 uv [[center_no_perspective]]; float4 w; };\n"
"vertex VO vs(uint v [[vertex_id]], uint inst [[instance_id]]) { float2 t = float2((v & 1) ? 1.0 : 0.0, (v & 2) ? 1.0 : 0.0); VO o; o.p = float4(t*2.0-1.0, 0, 1); o.idx = inst; o.uv = t*128.0; o.w = float4(1); return o; }\n"
"fragment float4 fs(VO i [[stage_in]], const device D *ssbo [[buffer(1)]], constant float4 &u [[buffer(2)]]) {\n"
"  D d = ssbo[i.idx]; float2 p = i.uv - d.a.xy;           // rect centre in a.xy, half size in a.zw, radius in b.x\n"
"  float2 q = abs(p) - d.a.zw + d.b.x; float2 sg = sign(d.c.xy);\n"
"  bool4 cr = bool4(q.x >= 0, q.y >= 0, all(q >= 0), any(q > 1000));\n"
"  float dist = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - d.b.x;\n"
"  float cov = saturate(0.5 - dist) * (sg.x + sg.y) * 0.5 * u.x;\n"
"  return float4(0,0,1,1) * cov; }\n";
int main(void) { @autoreleasepool {
  id<MTLDevice> dev = xemtl_device(); id<MTLCommandQueue> q = [dev newCommandQueue]; NSError *e;
  id<MTLLibrary> lib = [dev newLibraryWithSource:[NSString stringWithUTF8String:S] options:nil error:&e]; if (!lib) { puts(e.description.UTF8String); return 2; }
  MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new]; d.vertexFunction = [lib newFunctionWithName:@"vs"]; d.fragmentFunction = [lib newFunctionWithName:@"fs"];
  d.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm; { MTLRenderPipelineColorAttachmentDescriptor *c = d.colorAttachments[0]; c.blendingEnabled = YES; c.sourceRGBBlendFactor = c.sourceAlphaBlendFactor = MTLBlendFactorOne; c.destinationRGBBlendFactor = c.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha; }
  id<MTLRenderPipelineState> ps = [dev newRenderPipelineStateWithDescriptor:d error:&e]; if (!ps) { puts(e.description.UTF8String); return 2; }
  MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:128 height:128 mipmapped:NO]; td.usage = MTLTextureUsageRenderTarget; td.storageMode = MTLStorageModePrivate;
  id<MTLTexture> t = [dev newTextureWithDescriptor:td];
  float ssbo[3][12] = {{0},{0},{0}}; for (int k = 0; k < 3; k++) { float v[12] = {64,64,40,40, 40,0,0,0, 1,1,0,0}; memcpy(ssbo[k], v, 48); }
  float u[4] = {1,0,0,0};
  MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor]; rp.colorAttachments[0].texture = t; rp.colorAttachments[0].loadAction = MTLLoadActionClear; rp.colorAttachments[0].clearColor = MTLClearColorMake(1,1,1,1); rp.colorAttachments[0].storeAction = MTLStoreActionStore;
  id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> r = [cb renderCommandEncoderWithDescriptor:rp];
  [r setRenderPipelineState:ps]; [r setFragmentBytes:ssbo length:sizeof ssbo atIndex:1]; [r setFragmentBytes:u length:16 atIndex:2];
  [r drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4 instanceCount:1 baseInstance:0]; [r endEncoding];
  id<MTLBuffer> b = [dev newBufferWithLength:128*128*4 options:MTLResourceStorageModeShared]; id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
  [be copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(128,128,1) toBuffer:b destinationOffset:0 destinationBytesPerRow:512 destinationBytesPerImage:65536]; [be endEncoding];
  [cb commit]; [cb waitUntilCompleted]; if (cb.error) { puts(cb.error.description.UTF8String); return 2; }
  const uint8_t *p = b.contents; int inBad = 0, outBad = 0;
  for (int y = 0; y < 128; y++) for (int x = 0; x < 128; x++) { float dd = hypotf(x+.5f-64, y+.5f-64); if (fabsf(dd-40) < 1.6f) continue; const uint8_t *px = p + (y*128+x)*4;
    BOOL blue = px[0] > 200 && px[1] < 60 && px[2] < 60, white = px[0] > 200 && px[1] > 200 && px[2] > 200; if (dd < 40 && !blue) inBad++; if (dd > 40 && !white) outBad++; }
  const uint8_t *c = p + (5*128+5)*4, *m = p + (64*128+64)*4;
  printf("analytic-rrect SSBO/flat/noperspective: %s inside-bad %d outside-bad %d corner %u,%u,%u,%u centre %u,%u,%u,%u\n", inBad+outBad ? "FAIL" : "ok", inBad, outBad, c[0],c[1],c[2],c[3], m[0],m[1],m[2],m[3]);
}}
