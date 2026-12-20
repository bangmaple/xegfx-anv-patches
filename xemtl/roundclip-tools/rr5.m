// rr5: replay ONE captured Chrome Graphite draw (xecap capture dir) through the real Dawn MSL on XeMTL, one frame, 2432x544 target.
// usage: rr5 <drawdir> <vertex.metal> <fragment.metal> [texW texH]
#import <Metal/Metal.h>
#import "xemtl_load.h"
static NSData *rd(NSString *p) { return [NSData dataWithContentsOfFile:p]; }
int main(int argc, char **argv) { @autoreleasepool {
  NSString *dir = [NSString stringWithUTF8String:argv[1]];
  NSString *vs = [NSString stringWithContentsOfFile:[NSString stringWithUTF8String:argv[2]] encoding:NSUTF8StringEncoding error:nil], *fs = [NSString stringWithContentsOfFile:[NSString stringWithUTF8String:argv[3]] encoding:NSUTF8StringEncoding error:nil];
  NSString *meta = [NSString stringWithContentsOfFile:[dir stringByAppendingString:@"/meta.txt"] encoding:NSUTF8StringEncoding error:nil];
  long inst = 1, base = 0, vcount = 4; { NSScanner *s = [NSScanner scannerWithString:meta]; (void)s;
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"count (\\d+) inst (\\d+)( baseInstance (\\d+))?" options:0 error:nil]; NSTextCheckingResult *m = [re firstMatchInString:meta options:0 range:NSMakeRange(0, meta.length)];
    vcount = [[meta substringWithRange:[m rangeAtIndex:1]] integerValue]; inst = [[meta substringWithRange:[m rangeAtIndex:2]] integerValue]; if ([m rangeAtIndex:4].location != NSNotFound) base = [[meta substringWithRange:[m rangeAtIndex:4]] integerValue]; }
  id<MTLDevice> dev = xemtl_device(); id<MTLCommandQueue> q = [dev newCommandQueue]; NSError *e;
  id<MTLLibrary> lv = [dev newLibraryWithSource:vs options:nil error:&e]; if (!lv) { puts(e.description.UTF8String); return 2; }
  id<MTLLibrary> lf = [dev newLibraryWithSource:fs options:nil error:&e]; if (!lf) { puts(e.description.UTF8String); return 2; }
  MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new]; d.vertexFunction = [lv newFunctionWithName:@"dawn_entry_point"]; d.fragmentFunction = [lf newFunctionWithName:@"dawn_entry_point"];
  MTLRenderPipelineColorAttachmentDescriptor *c = d.colorAttachments[0]; c.pixelFormat = MTLPixelFormatBGRA8Unorm; c.blendingEnabled = YES;
  c.sourceRGBBlendFactor = c.sourceAlphaBlendFactor = MTLBlendFactorOne; c.destinationRGBBlendFactor = c.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
  id<MTLRenderPipelineState> ps = [dev newRenderPipelineStateWithDescriptor:d error:&e]; if (!ps) { puts(e.description.UTF8String); return 2; }
  const int W = 2432, H = 544; MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:W height:H mipmapped:NO]; td.usage = MTLTextureUsageRenderTarget; td.storageMode = MTLStorageModePrivate;
  id<MTLTexture> rt = [dev newTextureWithDescriptor:td];
  int tw = argc > 4 ? atoi(argv[4]) : 64, th = argc > 5 ? atoi(argv[5]) : 64; MTLTextureDescriptor *tt = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:tw height:th mipmapped:NO]; tt.usage = MTLTextureUsageShaderRead;
  id<MTLTexture> tex = [dev newTextureWithDescriptor:tt]; { uint32_t *px = malloc(tw*th*4); for (int y = 0; y < th; y++) for (int x = 0; x < tw; x++) px[y*tw+x] = 0xff000000u | (x*255/tw) << 16 | (y*255/th) << 8 | 0x40; [tex replaceRegion:MTLRegionMake2D(0,0,tw,th) mipmapLevel:0 withBytes:px bytesPerRow:tw*4]; }
  MTLSamplerDescriptor *sd = [MTLSamplerDescriptor new]; sd.minFilter = sd.magFilter = MTLSamplerMinMagFilterLinear; id<MTLSamplerState> smp = [dev newSamplerStateWithDescriptor:sd];
  MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor]; rp.colorAttachments[0].texture = rt; rp.colorAttachments[0].loadAction = MTLLoadActionClear; rp.colorAttachments[0].clearColor = MTLClearColorMake(1,1,1,1); rp.colorAttachments[0].storeAction = MTLStoreActionStore;
  id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> r = [cb renderCommandEncoderWithDescriptor:rp]; [r setRenderPipelineState:ps];
  NSString *names[] = {@"v1", @"v2", @"v3"}; for (int i = 0; i < 3; i++) { NSData *b = rd([NSString stringWithFormat:@"%@/%@.bin", dir, names[i]]); if (b) [r setVertexBytes:b.bytes length:b.length atIndex:i + 1]; }
  NSData *vb = rd([dir stringByAppendingString:@"/vb30.bin"]); if (vb) [r setVertexBytes:vb.bytes length:vb.length atIndex:30];
  NSData *f1 = rd([dir stringByAppendingString:@"/f1.bin"]); if (f1) [r setFragmentBytes:f1.bytes length:f1.length atIndex:1];
  NSData *fb = rd([dir stringByAppendingString:@"/fb30.bin"]); if (fb) [r setFragmentBytes:fb.bytes length:fb.length atIndex:30];
  [r setFragmentTexture:tex atIndex:0]; [r setFragmentSamplerState:smp atIndex:0];
  [r drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:vcount instanceCount:inst baseInstance:base]; [r endEncoding];
  id<MTLBuffer> out = [dev newBufferWithLength:W*H*4 options:MTLResourceStorageModeShared]; id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
  [be copyFromTexture:rt sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(W,H,1) toBuffer:out destinationOffset:0 destinationBytesPerRow:W*4 destinationBytesPerImage:W*H*4]; [be endEncoding];
  [cb commit]; [cb waitUntilCompleted]; if (cb.error) { puts(cb.error.description.UTF8String); return 2; }
  const uint32_t *p = out.contents; int x0 = W, y0 = H, x1 = -1, y1 = -1; for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) if (p[y*W+x] != 0xffffffffu) { if (x < x0) x0 = x; if (x > x1) x1 = x; if (y < y0) y0 = y; if (y > y1) y1 = y; }
  printf("draw %s: inst %ld base %ld; painted bbox x %d..%d y %d..%d\n", argv[1], inst, base, x0, x1, y0, y1);
  if (x1 < 0) { puts("nothing painted"); return 0; }
  int bw = x1 - x0 + 1, bh = y1 - y0 + 1, step = bw > 96 ? bw / 48 : 2; if (step < 1) step = 1;
  for (int y = y0; y <= y1; y += step * 2) { for (int x = x0; x <= x1; x += step) putchar(p[y*W+x] == 0xffffffffu ? '.' : '#'); putchar(10); }
  printf("corner(%d,%d)=%08x centre=%08x\n", x0, y0, p[y0*W+x0], p[((y0+y1)/2)*W+(x0+x1)/2]); }}
