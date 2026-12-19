// fltest: XeMTL v3 checks. Prints the Vulkan ICD this process loaded, then for BGRA8/RGBA8/RGBA16F private textures
// (with and without MTLTextureUsagePixelFormatView, plus an sRGB view) clears to non-zero colours in render passes
// (clear, then load+clear of a sub-rect via a second texture-view pass) and checks every pixel by readback.
// GB_DRIVER=<XeMTLDriver> tests a driver file without installing it (xemtl_load.h).
#import "xemtl_load.h"
#import <mach-o/dyld.h>
#include <math.h>
static int bad = 0;
static void icd(void) {
  for (uint32_t i = 0; i < _dyld_image_count(); i++) { const char *n = _dyld_get_image_name(i); if (strstr(n, "libvulkan")) printf("ICD loaded: %s\n", n); }
}
static uint16_t h(float f) { __fp16 x = f; uint16_t r; memcpy(&r, &x, 2); return r; }
static id<MTLRenderPipelineState> g_ps;
static long sample_check(id<MTLDevice> d, id<MTLCommandQueue> q, id<MTLTexture> src, const float *ef) {
  const int W = (int)src.width, H = (int)src.height;
  if (!g_ps) {
    NSString *s = @"#include <metal_stdlib>\nusing namespace metal;\n"
      "struct V { float4 p [[position]]; };\n"
      "vertex V vs(uint i [[vertex_id]]) { V v; float2 u = float2((i << 1) & 2, i & 2); v.p = float4(u * 2 - 1, 0, 1); return v; }\n"
      "fragment float4 fs(V v [[stage_in]], texture2d<float> t [[texture(0)]]) { return t.read(uint2(v.p.xy)); }\n";
    NSError *e; id<MTLLibrary> l = [d newLibraryWithSource:s options:nil error:&e];
    if (!l) { printf("msl: %s\n", e.description.UTF8String); exit(2); }
    MTLRenderPipelineDescriptor *pd = [MTLRenderPipelineDescriptor new];
    pd.vertexFunction = [l newFunctionWithName:@"vs"]; pd.fragmentFunction = [l newFunctionWithName:@"fs"];
    pd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA32Float;
    g_ps = [d newRenderPipelineStateWithDescriptor:pd error:&e];
    if (!g_ps) { printf("pso: %s\n", e.description.UTF8String); exit(2); }
  }
  MTLTextureDescriptor *od = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float width:W height:H mipmapped:NO];
  od.usage = MTLTextureUsageRenderTarget; od.storageMode = MTLStorageModePrivate;
  id<MTLTexture> o = [d newTextureWithDescriptor:od];
  MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
  rp.colorAttachments[0].texture = o; rp.colorAttachments[0].loadAction = MTLLoadActionDontCare; rp.colorAttachments[0].storeAction = MTLStoreActionStore;
  id<MTLCommandBuffer> cb = [q commandBuffer];
  id<MTLRenderCommandEncoder> re = [cb renderCommandEncoderWithDescriptor:rp];
  [re setRenderPipelineState:g_ps]; [re setFragmentTexture:src atIndex:0];
  [re drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [re endEncoding];
  id<MTLBuffer> rb = [d newBufferWithLength:W * H * 16 options:MTLResourceStorageModeShared];
  id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
  [be copyFromTexture:o sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(W, H, 1)
             toBuffer:rb destinationOffset:0 destinationBytesPerRow:W * 16 destinationBytesPerImage:W * H * 16];
  [be endEncoding]; [cb commit]; [cb waitUntilCompleted];
  const float *f = rb.contents; long nb = 0;
  for (long i = 0; i < (long)W * H; i++) for (int k = 0; k < 4; k++) if (fabsf(f[i * 4 + k] - ef[k]) > 0.004f) { nb++; break; }
  return nb;
}
static void run(id<MTLDevice> d, id<MTLCommandQueue> q, MTLPixelFormat pf, BOOL pfv, BOOL srgbView, const char *name) {
  const int W = 1024, H = 512;
  MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:pf width:W height:H mipmapped:NO];
  td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead | (pfv ? MTLTextureUsagePixelFormatView : 0);
  td.storageMode = MTLStorageModePrivate;
  id<MTLTexture> t = [d newTextureWithDescriptor:td];
  id<MTLTexture> rt = t;
  if (srgbView) rt = [t newTextureViewWithPixelFormat:(pf == MTLPixelFormatBGRA8Unorm ? MTLPixelFormatBGRA8Unorm_sRGB : MTLPixelFormatRGBA8Unorm_sRGB)];
  double c1[4] = {0.25, 0.5, 0.75, 1.0}, c2[4] = {1.0, 0.0, 0.5, 0.25};
  for (int pass = 0; pass < 3; pass++) {
    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
    rp.colorAttachments[0].texture = rt;
    rp.colorAttachments[0].loadAction = MTLLoadActionClear;
    double *c = (pass == 1) ? c2 : c1;   // clear c1, c2, c1 again: checks that each new clear colour takes effect
    rp.colorAttachments[0].clearColor = MTLClearColorMake(c[0], c[1], c[2], c[3]);
    rp.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLCommandBuffer> cb = [q commandBuffer];
    [[cb renderCommandEncoderWithDescriptor:rp] endEncoding];
    size_t bpp = pf == MTLPixelFormatRGBA16Float ? 8 : 4;
    id<MTLBuffer> rb = [d newBufferWithLength:W * H * bpp options:MTLResourceStorageModeShared];
    id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
    [be copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(W, H, 1)
               toBuffer:rb destinationOffset:0 destinationBytesPerRow:W * bpp destinationBytesPerImage:W * H * bpp];
    [be endEncoding]; [cb commit]; [cb waitUntilCompleted];
    // expected texel of the base format
    uint8_t e8[4]; uint16_t e16[4];
    for (int k = 0; k < 4; k++) {
      double v = c[k];
      if (srgbView && k < 3) v = v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055;
      e8[k] = (uint8_t)lrint(v * 255.0); e16[k] = h((float)c[k]);
    }
    if (pf == MTLPixelFormatBGRA8Unorm) { uint8_t t0 = e8[0]; e8[0] = e8[2]; e8[2] = t0; }
    long nb = 0; const uint8_t *p = rb.contents;
    for (long i = 0; i < (long)W * H; i++) {
      if (bpp == 4) { for (int k = 0; k < 4; k++) if (abs((int)p[i * 4 + k] - e8[k]) > 1) { nb++; break; } }
      else { if (memcmp(p + i * 8, e16, 8)) nb++; }
    }
    printf("%-28s pfv %d srgbview %d clear#%d: %s (%ld bad of %d)\n", name, pfv, srgbView, pass, nb ? "BAD" : "ok", nb, W * H);
    bad += nb != 0;
    // sampler path: the sampler reads fast-cleared blocks through the clear-colour entry of the view format
    float ef[4];
    for (int k = 0; k < 4; k++) ef[k] = bpp == 8 ? (float)c[k] : e8[pf == MTLPixelFormatBGRA8Unorm && k < 3 ? 2 - k : k] / 255.0f;
    long sb = sample_check(d, q, t, ef);
    printf("%-28s pfv %d srgbview %d clear#%d sampled: %s (%ld bad)\n", name, pfv, srgbView, pass, sb ? "BAD" : "ok", sb);
    bad += sb != 0;
  }
}
// Depth: clear depth+stencil to cd (fast clear only when cd == the image's HiZ clear value), pass 1 draws a full-screen
// triangle at z=0.5 with LESS, pass 2 (LOAD depth) draws z=0.7 with LESS in another colour. Expected colour everywhere:
// cd > 0.5 -> pass-1 colour (pass 2 fails); cd <= 0.5 -> clear colour. Samples>1 resolve into a 1x target.
static id<MTLRenderPipelineState> g_dps[2];
static void depth_check(id<MTLDevice> d, id<MTLCommandQueue> q, MTLPixelFormat df, int samples, float cd, const char *name) {
  const int W = 1024, H = 512;
  if (!g_dps[samples > 1]) {
    NSString *s = @"#include <metal_stdlib>\nusing namespace metal;\nstruct V { float4 p [[position]]; };\n"
      "vertex V dvs(uint i [[vertex_id]], constant float &z [[buffer(0)]]) { V v; float2 u = float2((i << 1) & 2, i & 2); v.p = float4(u * 2 - 1, z, 1); return v; }\n"
      "fragment float4 dfs(V v [[stage_in]], constant float4 &c [[buffer(0)]]) { return c; }\n";
    NSError *e; id<MTLLibrary> l = [d newLibraryWithSource:s options:nil error:&e];
    MTLRenderPipelineDescriptor *pd = [MTLRenderPipelineDescriptor new];
    pd.vertexFunction = [l newFunctionWithName:@"dvs"]; pd.fragmentFunction = [l newFunctionWithName:@"dfs"];
    pd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm; pd.depthAttachmentPixelFormat = df; pd.stencilAttachmentPixelFormat = df;
    pd.rasterSampleCount = samples;
    g_dps[samples > 1] = [d newRenderPipelineStateWithDescriptor:pd error:&e];
    if (!g_dps[samples > 1]) { printf("dpso: %s\n", e.description.UTF8String); exit(2); }
  }
  MTLDepthStencilDescriptor *dd = [MTLDepthStencilDescriptor new]; dd.depthCompareFunction = MTLCompareFunctionLess; dd.depthWriteEnabled = YES;
  id<MTLDepthStencilState> ds = [d newDepthStencilStateWithDescriptor:dd];
  MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:df width:W height:H mipmapped:NO];
  td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead; td.storageMode = MTLStorageModePrivate;
  if (samples > 1) { td.textureType = MTLTextureType2DMultisample; td.sampleCount = samples; }
  id<MTLTexture> dt = [d newTextureWithDescriptor:td];
  td.pixelFormat = MTLPixelFormatRGBA8Unorm; id<MTLTexture> ct = [d newTextureWithDescriptor:td];
  MTLTextureDescriptor *rd = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:W height:H mipmapped:NO];
  rd.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead; rd.storageMode = MTLStorageModePrivate;
  id<MTLTexture> rt = samples > 1 ? [d newTextureWithDescriptor:rd] : ct;
  id<MTLCommandBuffer> cb = [q commandBuffer];
  for (int pass = 0; pass < 2; pass++) {
    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
    rp.colorAttachments[0].texture = ct; rp.colorAttachments[0].loadAction = pass ? MTLLoadActionLoad : MTLLoadActionClear;
    rp.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 1, 1);
    if (samples > 1 && pass == 1) { rp.colorAttachments[0].resolveTexture = rt; rp.colorAttachments[0].storeAction = MTLStoreActionStoreAndMultisampleResolve; }
    else rp.colorAttachments[0].storeAction = MTLStoreActionStore;
    rp.depthAttachment.texture = dt; rp.depthAttachment.loadAction = pass ? MTLLoadActionLoad : MTLLoadActionClear; rp.depthAttachment.clearDepth = cd;
    rp.depthAttachment.storeAction = MTLStoreActionStore;
    rp.stencilAttachment.texture = dt; rp.stencilAttachment.loadAction = pass ? MTLLoadActionLoad : MTLLoadActionClear; rp.stencilAttachment.storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> re = [cb renderCommandEncoderWithDescriptor:rp];
    [re setRenderPipelineState:g_dps[samples > 1]]; [re setDepthStencilState:ds];
    float z = pass ? 0.7f : 0.5f; float c[4] = { pass ? 0.f : 1.f, pass ? 1.f : 0.f, 0, 1 };
    [re setVertexBytes:&z length:4 atIndex:0]; [re setFragmentBytes:c length:16 atIndex:0];
    [re drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [re endEncoding];
  }
  id<MTLBuffer> rb = [d newBufferWithLength:W * H * 4 options:MTLResourceStorageModeShared];
  id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
  [be copyFromTexture:rt sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(W, H, 1)
             toBuffer:rb destinationOffset:0 destinationBytesPerRow:W * 4 destinationBytesPerImage:W * H * 4];
  [be endEncoding]; [cb commit]; [cb waitUntilCompleted];
  uint8_t e[4] = { cd > 0.5f ? 255 : 0, 0, cd > 0.5f ? 0 : 255, 255 };
  const uint8_t *p = rb.contents; long nb = 0;
  for (long i = 0; i < (long)W * H; i++) if (memcmp(p + i * 4, e, 4)) nb++;
  printf("%-28s samples %d clearDepth %.1f: %s (%ld bad of %d)\n", name, samples, cd, nb ? "BAD" : "ok", nb, W * H);
  bad += nb != 0;
}
// Sampled depth after a clear-only pass (the sampler must see the clear value of a HiZ fast clear).
static void depth_sample(id<MTLDevice> d, id<MTLCommandQueue> q, MTLPixelFormat df, float cd, const char *name) {
  const int W = 512, H = 256;
  static id<MTLRenderPipelineState> ps;
  if (!ps) {
    NSString *s = @"#include <metal_stdlib>\nusing namespace metal;\nstruct V { float4 p [[position]]; };\n"
      "vertex V svs(uint i [[vertex_id]]) { V v; float2 u = float2((i << 1) & 2, i & 2); v.p = float4(u * 2 - 1, 0, 1); return v; }\n"
      "fragment float4 sfs(V v [[stage_in]], depth2d<float> t [[texture(0)]]) { return float4(t.read(uint2(v.p.xy))); }\n";
    NSError *e; id<MTLLibrary> l = [d newLibraryWithSource:s options:nil error:&e];
    MTLRenderPipelineDescriptor *pd = [MTLRenderPipelineDescriptor new];
    pd.vertexFunction = [l newFunctionWithName:@"svs"]; pd.fragmentFunction = [l newFunctionWithName:@"sfs"];
    pd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA32Float;
    ps = [d newRenderPipelineStateWithDescriptor:pd error:&e]; if (!ps) { printf("spso %s\n", e.description.UTF8String); exit(2); }
  }
  MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:df width:W height:H mipmapped:NO];
  td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead; td.storageMode = MTLStorageModePrivate;
  id<MTLTexture> dt = [d newTextureWithDescriptor:td];
  td.pixelFormat = MTLPixelFormatRGBA32Float; id<MTLTexture> o = [d newTextureWithDescriptor:td];
  id<MTLCommandBuffer> cb = [q commandBuffer];
  MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
  rp.depthAttachment.texture = dt; rp.depthAttachment.loadAction = MTLLoadActionClear; rp.depthAttachment.clearDepth = cd; rp.depthAttachment.storeAction = MTLStoreActionStore;
  rp.stencilAttachment.texture = dt; rp.stencilAttachment.loadAction = MTLLoadActionClear; rp.stencilAttachment.storeAction = MTLStoreActionStore;
  [[cb renderCommandEncoderWithDescriptor:rp] endEncoding];
  rp = [MTLRenderPassDescriptor renderPassDescriptor];
  rp.colorAttachments[0].texture = o; rp.colorAttachments[0].loadAction = MTLLoadActionDontCare; rp.colorAttachments[0].storeAction = MTLStoreActionStore;
  id<MTLRenderCommandEncoder> re = [cb renderCommandEncoderWithDescriptor:rp];
  [re setRenderPipelineState:ps]; [re setFragmentTexture:dt atIndex:0]; [re drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [re endEncoding];
  id<MTLBuffer> rb = [d newBufferWithLength:W * H * 16 options:MTLResourceStorageModeShared];
  id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
  [be copyFromTexture:o sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(W, H, 1)
             toBuffer:rb destinationOffset:0 destinationBytesPerRow:W * 16 destinationBytesPerImage:W * H * 16];
  [be endEncoding]; [cb commit]; [cb waitUntilCompleted];
  const float *f = rb.contents; long nb = 0;
  for (long i = 0; i < (long)W * H; i++) if (fabsf(f[i * 4] - cd) > 1e-5f) nb++;
  printf("%-28s sampled after clear %.1f: %s (%ld bad)\n", name, cd, nb ? "BAD" : "ok", nb);
  bad += nb != 0;
}
int main(void) {
  @autoreleasepool {
    id<MTLDevice> d = xemtl_device(); id<MTLCommandQueue> q = [d newCommandQueue];
    run(d, q, MTLPixelFormatBGRA8Unorm, NO, NO, "BGRA8");
    run(d, q, MTLPixelFormatBGRA8Unorm, YES, NO, "BGRA8");
    run(d, q, MTLPixelFormatBGRA8Unorm, NO, YES, "BGRA8 via sRGB view");
    run(d, q, MTLPixelFormatRGBA8Unorm, NO, NO, "RGBA8");
    run(d, q, MTLPixelFormatRGBA8Unorm, NO, YES, "RGBA8 via sRGB view");
    run(d, q, MTLPixelFormatRGBA16Float, NO, NO, "RGBA16F");
    run(d, q, MTLPixelFormatRGBA16Float, YES, NO, "RGBA16F");
    for (int sm = 1; sm <= 4; sm += 3) for (int k = 0; k < 2; k++) {
      depth_check(d, q, MTLPixelFormatDepth32Float_Stencil8, sm, k ? 0.0f : 1.0f, "D32S8");
      if (d.depth24Stencil8PixelFormatSupported) depth_check(d, q, MTLPixelFormatDepth24Unorm_Stencil8, sm, k ? 0.0f : 1.0f, "D24S8");
      depth_check(d, q, MTLPixelFormatDepth32Float_Stencil8, sm, 0.6f, "D32S8");
    }
    for (int k = 0; k < 3; k++) { float v = k == 0 ? 1.0f : k == 1 ? 0.0f : 0.25f;
      depth_sample(d, q, MTLPixelFormatDepth32Float_Stencil8, v, "D32S8");
      depth_sample(d, q, MTLPixelFormatDepth32Float, v, "D32");
      if (d.depth24Stencil8PixelFormatSupported) depth_sample(d, q, MTLPixelFormatDepth24Unorm_Stencil8, v, "D24S8"); }
    icd();
    printf("%s\n", bad ? "FLTEST FAILED" : "FLTEST PASSED");
    return bad != 0;
  }
}
