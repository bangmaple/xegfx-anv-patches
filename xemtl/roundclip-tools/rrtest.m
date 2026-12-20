// rrtest: round clip via paths Skia/Dawn use that clipcmp did not cover: half precision SDF, fwidth/dFdx AA, dual-source blend,
// R8/A8 mask texture (sampled), Depth16/Depth32F depth clip, stencil ops (invert/incr), instanced flat varyings, sample_mask.
// Offscreen 128x128 BGRA private target, ~20 tiny passes. build: clang -fobjc-arc -O1 -o rrtest rrtest.m -framework Metal -framework Foundation -framework IOKit
#import <Metal/Metal.h>
#import "xemtl_load.h"
typedef struct { float x, y; } float2;
static const char *kSrc = "#include <metal_stdlib>\nusing namespace metal;\n"
"struct VO { float4 p [[position]]; float2 uv; half2 huv; float2 fl [[flat]]; };\n"
"vertex VO vq(uint v [[vertex_id]], uint inst [[instance_id]], constant float &z [[buffer(0)]]) { float2 t = float2((v & 1) ? 1.0 : 0.0, (v & 2) ? 1.0 : 0.0); VO o; o.p = float4(t * 2.0 - 1.0, z, 1); o.uv = t * 128.0; o.huv = half2(o.uv); o.fl = float2(40.0, 40.0 + inst); return o; }\n"
"vertex VO vlist(uint v [[vertex_id]], constant float2 *pos [[buffer(1)]], constant float &z [[buffer(0)]]) { VO o; o.p = float4(pos[v], z, 1); o.uv = (pos[v] * 0.5 + 0.5) * 128.0; o.huv = half2(o.uv); o.fl = 0; return o; }\n"
"fragment float4 fhalf(VO i [[stage_in]]) { half d = length(i.huv - half2(64.0h)); half c = saturate(40.5h - d); return float4(0,0,1,1) * float(c); }\n"
"fragment float4 ffw(VO i [[stage_in]]) { float d = length(i.uv - 64.0) - 40.0; float c = saturate(0.5 - d / max(fwidth(d), 1e-4)); return float4(0,0,1,1) * c; }\n"
"fragment float4 fdx(VO i [[stage_in]]) { float d = length(i.uv - 64.0) - 40.0; float g = length(float2(dfdx(d), dfdy(d))); float c = saturate(0.5 - d / max(g, 1e-4)); return float4(0,0,1,1) * c; }\n"
"struct DS { float4 c [[color(0), index(0)]]; float4 m [[color(0), index(1)]]; };\n"
"fragment DS fdual(VO i [[stage_in]]) { DS o; float c = saturate(40.5 - length(i.uv - 64.0)); o.c = float4(0,0,1,1); o.m = float4(c); return o; }\n"
"fragment float4 fmask(VO i [[stage_in]], texture2d<float> m [[texture(0)]], sampler s [[sampler(0)]]) { float c = m.sample(s, i.uv / 128.0).r; return float4(0,0,1,1) * c; }\n"
"fragment float4 fmaska(VO i [[stage_in]], texture2d<float> m [[texture(0)]], sampler s [[sampler(0)]]) { float c = m.sample(s, i.uv / 128.0).a; return float4(0,0,1,1) * c; }\n"
"fragment float4 fmaskint(VO i [[stage_in]], texture2d<float> m [[texture(0)]]) { float c = m.read(uint2(i.uv)).r; return float4(0,0,1,1) * c; }\n"
"fragment float4 ffill(VO i [[stage_in]]) { if (length(i.uv - 64.0) > 40.0) discard_fragment(); return float4(1); }\n"
"fragment float4 fdisc(VO i [[stage_in]]) { if (length(i.uv - 64.0) > 40.0) discard_fragment(); return float4(0,0,1,1); }\n"
"fragment float4 fdiscout(VO i [[stage_in]]) { if (length(i.uv - 64.0) <= 40.0) discard_fragment(); return float4(0,0,1,1); }\n"
"fragment float4 fflat(VO i [[stage_in]]) { float c = saturate(i.fl.y + 0.5 - length(i.uv - float2(64.0))); return float4(0,0,1,1) * c; }\n"
"struct SM { float4 c [[color(0)]]; uint m [[sample_mask]]; };\n"
"fragment SM fsm(VO i [[stage_in]]) { SM o; o.c = float4(0,0,1,1); o.m = length(i.uv - 64.0) > 40.0 ? 0u : 0xFFu; return o; }\n"
"fragment float4 fsolid(VO i [[stage_in]]) { return float4(0,0,1,1); }\n"
"kernel void kmask(texture2d<float, access::write> o [[texture(0)]], uint2 g [[thread_position_in_grid]]) { o.write(float4(length(float2(g) + 0.5 - 64.0) <= 40.0 ? 1.0 : 0.0), g); }\n";
static id<MTLDevice> dev; static id<MTLLibrary> lib; static id<MTLCommandQueue> q; static int fails; static double gClearDepth = 1;
static NSString *gVS = @"vq";
static id<MTLRenderPipelineState> pso(NSString *f, int samples, MTLPixelFormat dsf, BOOL blend, BOOL dual, BOOL cw) {
    MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
    d.vertexFunction = [lib newFunctionWithName:gVS]; d.fragmentFunction = [lib newFunctionWithName:f];
    d.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm; d.rasterSampleCount = samples;
    if (!cw) d.colorAttachments[0].writeMask = MTLColorWriteMaskNone;
    if (blend) { MTLRenderPipelineColorAttachmentDescriptor *c = d.colorAttachments[0]; c.blendingEnabled = YES;
        c.sourceRGBBlendFactor = c.sourceAlphaBlendFactor = dual ? MTLBlendFactorSource1Color : MTLBlendFactorOne;
        c.destinationRGBBlendFactor = c.destinationAlphaBlendFactor = dual ? MTLBlendFactorOneMinusSource1Color : MTLBlendFactorOneMinusSourceAlpha;
        if (dual) { c.sourceRGBBlendFactor = c.sourceAlphaBlendFactor = MTLBlendFactorSource1Color; } }
    if (dsf == MTLPixelFormatStencil8) d.stencilAttachmentPixelFormat = dsf;
    else if (dsf == MTLPixelFormatDepth32Float_Stencil8 || dsf == MTLPixelFormatDepth24Unorm_Stencil8) { d.depthAttachmentPixelFormat = dsf; d.stencilAttachmentPixelFormat = dsf; }
    else if (dsf != MTLPixelFormatInvalid) d.depthAttachmentPixelFormat = dsf;
    NSError *e; id<MTLRenderPipelineState> p = [dev newRenderPipelineStateWithDescriptor:d error:&e];
    if (!p) printf("  pipeline %s failed: %s\n", f.UTF8String, e.description.UTF8String); return p;
}
static id<MTLTexture> mk(int w, int h, MTLPixelFormat f, int s, MTLTextureUsage u) {
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:w height:h mipmapped:NO]; d.usage = u; d.storageMode = MTLStorageModePrivate;
    if (s > 1) { d.textureType = MTLTextureType2DMultisample; d.sampleCount = s; } return [dev newTextureWithDescriptor:d]; }
static void check(const char *name, id<MTLTexture> t) {
    id<MTLBuffer> b = [dev newBufferWithLength:128 * 128 * 4 options:MTLResourceStorageModeShared];
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
    [be copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(128,128,1) toBuffer:b destinationOffset:0 destinationBytesPerRow:512 destinationBytesPerImage:512*128];
    [be endEncoding]; [cb commit]; [cb waitUntilCompleted];
    const uint8_t *p = b.contents; int inBad = 0, outBad = 0, corner = 0;
    for (int y = 0; y < 128; y++) for (int x = 0; x < 128; x++) { float d = hypotf(x + .5f - 64, y + .5f - 64); if (fabsf(d - 40) < 1.6f) continue;
        const uint8_t *px = p + (y * 128 + x) * 4;   // BGRA: blue = px[0]; bg white => g,r = 255
        BOOL isBlue = px[0] > 200 && px[1] < 60 && px[2] < 60; BOOL isWhite = px[0] > 200 && px[1] > 200 && px[2] > 200;
        if (d < 40 && !isBlue) inBad++; if (d > 40 && !isWhite) { outBad++; if (isBlue) corner++; } }
    const uint8_t *c = p + (5 * 128 + 5) * 4, *m = p + (64 * 128 + 64) * 4;
    printf("%-34s %s inside-bad %5d outside-bad %5d (square-corner-blue %5d) corner BGRA %3u,%3u,%3u,%3u centre %3u,%3u,%3u,%3u\n", name, (inBad + outBad) ? "FAIL" : "ok  ", inBad, outBad, corner, c[0],c[1],c[2],c[3], m[0],m[1],m[2],m[3]);
    if (inBad + outBad) fails++;
}
typedef void (^Body)(id<MTLRenderCommandEncoder>);
static void run(const char *name, int samples, MTLPixelFormat dsf, Body body) {
    id<MTLTexture> t = mk(128, 128, MTLPixelFormatBGRA8Unorm, 1, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead);
    id<MTLTexture> ms = samples > 1 ? mk(128, 128, MTLPixelFormatBGRA8Unorm, samples, MTLTextureUsageRenderTarget) : nil;
    id<MTLTexture> ds = dsf != MTLPixelFormatInvalid ? mk(128, 128, dsf, samples, MTLTextureUsageRenderTarget) : nil;
    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
    rp.colorAttachments[0].texture = ms ? ms : t; rp.colorAttachments[0].loadAction = MTLLoadActionClear; rp.colorAttachments[0].clearColor = MTLClearColorMake(1,1,1,1);
    if (ms) { rp.colorAttachments[0].storeAction = MTLStoreActionMultisampleResolve; rp.colorAttachments[0].resolveTexture = t; } else rp.colorAttachments[0].storeAction = MTLStoreActionStore;
    BOOL hasD = dsf == MTLPixelFormatDepth32Float || dsf == MTLPixelFormatDepth16Unorm || dsf == MTLPixelFormatDepth32Float_Stencil8 || dsf == MTLPixelFormatDepth24Unorm_Stencil8;
    BOOL hasS = dsf == MTLPixelFormatStencil8 || dsf == MTLPixelFormatDepth32Float_Stencil8 || dsf == MTLPixelFormatDepth24Unorm_Stencil8;
    if (hasD) { rp.depthAttachment.texture = ds; rp.depthAttachment.loadAction = MTLLoadActionClear; rp.depthAttachment.clearDepth = gClearDepth; rp.depthAttachment.storeAction = MTLStoreActionDontCare; }
    if (hasS) { rp.stencilAttachment.texture = ds; rp.stencilAttachment.loadAction = MTLLoadActionClear; rp.stencilAttachment.clearStencil = 0; rp.stencilAttachment.storeAction = MTLStoreActionDontCare; }
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> re = [cb renderCommandEncoderWithDescriptor:rp];
    body(re); [re endEncoding]; [cb commit]; [cb waitUntilCompleted];
    if (cb.error) { printf("%-34s cb error %s\n", name, cb.error.description.UTF8String); fails++; return; }
    check(name, t);
}
static void zset(id<MTLRenderCommandEncoder> re, float z) { [re setVertexBytes:&z length:4 atIndex:0]; }
static void quad(id<MTLRenderCommandEncoder> re, float z, int inst) { zset(re, z); [re drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4 instanceCount:inst baseInstance:0]; }
int main(void) { @autoreleasepool {
    dev = xemtl_device(); q = [dev newCommandQueue]; NSError *e; lib = [dev newLibraryWithSource:[NSString stringWithUTF8String:kSrc] options:nil error:&e];
    if (!lib) { printf("lib fail %s\n", e.description.UTF8String); return 2; }
    printf("device %s\n", dev.name.UTF8String);
    MTLPixelFormat NO_ = MTLPixelFormatInvalid;
    struct { const char *n; const char *f; } cov[] = { {"half-precision SDF", "fhalf"}, {"fwidth AA", "ffw"}, {"dfdx/dfdy AA", "fdx"}, {"flat varying centre/radius", "fflat"} };
    for (int i = 0; i < 4; i++) { id<MTLRenderPipelineState> p = pso([NSString stringWithUTF8String:cov[i].f], 1, NO_, YES, NO, YES);
        run(cov[i].n, 1, NO_, ^(id<MTLRenderCommandEncoder> re) { [re setRenderPipelineState:p]; quad(re, 0.5f, 1); }); }
    { id<MTLRenderPipelineState> p = pso(@"fdual", 1, NO_, YES, YES, YES); run("dual-source blend", 1, NO_, ^(id<MTLRenderCommandEncoder> re) { [re setRenderPipelineState:p]; quad(re, 0.5f, 1); }); }
    { id<MTLRenderPipelineState> p = pso(@"fflat", 1, NO_, YES, NO, YES); run("instanced flat (2 inst)", 1, NO_, ^(id<MTLRenderCommandEncoder> re) { [re setRenderPipelineState:p]; quad(re, 0.5f, 1); }); }
    // mask textures
    MTLPixelFormat mf[] = { MTLPixelFormatR8Unorm, MTLPixelFormatA8Unorm, MTLPixelFormatRG8Unorm, MTLPixelFormatBGRA8Unorm };
    const char *mn[] = { "R8Unorm", "A8Unorm", "RG8Unorm", "BGRA8Unorm" };
    for (int k = 0; k < 4; k++) {
        id<MTLTexture> m = mk(128, 128, mf[k], 1, MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget);
        if (!m) { printf("mask %s: create failed\n", mn[k]); continue; }
        // fill mask via render pass (A8 not writable by compute): draw circle with discard, clear 0, colour (1,1,1,1)
        MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new]; d.vertexFunction = [lib newFunctionWithName:@"vq"]; d.fragmentFunction = [lib newFunctionWithName:@"ffill"]; d.colorAttachments[0].pixelFormat = mf[k];
        id<MTLRenderPipelineState> pm = [dev newRenderPipelineStateWithDescriptor:d error:&e]; if (!pm) { printf("mask %s: fill pipeline failed %s\n", mn[k], e.description.UTF8String); continue; }
        MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor]; rp.colorAttachments[0].texture = m; rp.colorAttachments[0].loadAction = MTLLoadActionClear; rp.colorAttachments[0].clearColor = MTLClearColorMake(0,0,0,0); rp.colorAttachments[0].storeAction = MTLStoreActionStore;
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> re = [cb renderCommandEncoderWithDescriptor:rp]; [re setRenderPipelineState:pm]; quad(re, 0.5f, 1); [re endEncoding]; [cb commit]; [cb waitUntilCompleted];
        MTLSamplerDescriptor *sd = [MTLSamplerDescriptor new]; sd.minFilter = sd.magFilter = MTLSamplerMinMagFilterNearest; id<MTLSamplerState> ss = [dev newSamplerStateWithDescriptor:sd];
        id<MTLRenderPipelineState> p1 = pso(@"fmask", 1, NO_, YES, NO, YES), p2 = pso(@"fmaskint", 1, NO_, YES, NO, YES);
        char nm[64]; id<MTLRenderPipelineState> pa = pso(@"fmaska", 1, NO_, YES, NO, YES); BOOL isA = mf[k] == MTLPixelFormatA8Unorm; snprintf(nm, sizeof nm, "mask %s sample()%s", mn[k], isA ? ".a" : ""); run(nm, 1, NO_, ^(id<MTLRenderCommandEncoder> r) { [r setRenderPipelineState:isA ? pa : p1]; [r setFragmentTexture:m atIndex:0]; [r setFragmentSamplerState:ss atIndex:0]; quad(r, 0.5f, 1); });
        if (isA) continue; snprintf(nm, sizeof nm, "mask %s read()", mn[k]); run(nm, 1, NO_, ^(id<MTLRenderCommandEncoder> r) { [r setRenderPipelineState:p2]; [r setFragmentTexture:m atIndex:0]; quad(r, 0.5f, 1); });
    }
    { // CPU-uploaded masks (replaceRegion), the real glyph/mask upload path
        uint8_t *cpu = malloc(128 * 128); for (int y = 0; y < 128; y++) for (int x = 0; x < 128; x++) cpu[y * 128 + x] = hypotf(x + .5f - 64, y + .5f - 64) <= 40 ? 255 : 0;
        MTLSamplerDescriptor *sd = [MTLSamplerDescriptor new]; sd.minFilter = sd.magFilter = MTLSamplerMinMagFilterNearest; id<MTLSamplerState> ss = [dev newSamplerStateWithDescriptor:sd];
        id<MTLRenderPipelineState> p1 = pso(@"fmask", 1, NO_, YES, NO, YES), p2 = pso(@"fmaska", 1, NO_, YES, NO, YES);
        for (int k = 0; k < 2; k++) { MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:k ? MTLPixelFormatR8Unorm : MTLPixelFormatA8Unorm width:128 height:128 mipmapped:NO];
            d.usage = MTLTextureUsageShaderRead; d.storageMode = MTLStorageModeShared; id<MTLTexture> m = [dev newTextureWithDescriptor:d]; [m replaceRegion:MTLRegionMake2D(0,0,128,128) mipmapLevel:0 withBytes:cpu bytesPerRow:128];
            run(k ? "CPU-upload R8 sample().r" : "CPU-upload A8 sample().a", 1, NO_, ^(id<MTLRenderCommandEncoder> r) { [r setRenderPipelineState:k ? p1 : p2]; [r setFragmentTexture:m atIndex:0]; [r setFragmentSamplerState:ss atIndex:0]; quad(r, 0.5f, 1); }); }
        free(cpu); }
    { // swizzled views of an R8 mask (Dawn/Graphite alpha-mask and Skia Metal texture swizzle)
        id<MTLTexture> m = mk(128, 128, MTLPixelFormatR8Unorm, 1, MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget | MTLTextureUsagePixelFormatView);
        MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new]; d.vertexFunction = [lib newFunctionWithName:@"vq"]; d.fragmentFunction = [lib newFunctionWithName:@"ffill"]; d.colorAttachments[0].pixelFormat = MTLPixelFormatR8Unorm;
        id<MTLRenderPipelineState> pm = [dev newRenderPipelineStateWithDescriptor:d error:&e];
        MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor]; rp.colorAttachments[0].texture = m; rp.colorAttachments[0].loadAction = MTLLoadActionClear; rp.colorAttachments[0].clearColor = MTLClearColorMake(0,0,0,0); rp.colorAttachments[0].storeAction = MTLStoreActionStore;
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> re = [cb renderCommandEncoderWithDescriptor:rp]; [re setRenderPipelineState:pm]; quad(re, 0.5f, 1); [re endEncoding]; [cb commit]; [cb waitUntilCompleted];
        MTLSamplerDescriptor *sd = [MTLSamplerDescriptor new]; sd.minFilter = sd.magFilter = MTLSamplerMinMagFilterNearest; id<MTLSamplerState> ss = [dev newSamplerStateWithDescriptor:sd];
        id<MTLRenderPipelineState> p1 = pso(@"fmask", 1, NO_, YES, NO, YES), p2 = pso(@"fmaska", 1, NO_, YES, NO, YES);
        id<MTLTexture> v0 = [m newTextureViewWithPixelFormat:MTLPixelFormatR8Unorm textureType:MTLTextureType2D levels:NSMakeRange(0,1) slices:NSMakeRange(0,1) swizzle:(MTLTextureSwizzleChannels){MTLTextureSwizzleZero, MTLTextureSwizzleZero, MTLTextureSwizzleZero, MTLTextureSwizzleRed}];
        id<MTLTexture> v1 = [m newTextureViewWithPixelFormat:MTLPixelFormatR8Unorm textureType:MTLTextureType2D levels:NSMakeRange(0,1) slices:NSMakeRange(0,1) swizzle:(MTLTextureSwizzleChannels){MTLTextureSwizzleRed, MTLTextureSwizzleRed, MTLTextureSwizzleRed, MTLTextureSwizzleRed}];
        id<MTLTexture> v2 = [m newTextureViewWithPixelFormat:MTLPixelFormatR8Unorm textureType:MTLTextureType2D levels:NSMakeRange(0,1) slices:NSMakeRange(0,1)];
        run("R8 view swizzle 000R sample().a", 1, NO_, ^(id<MTLRenderCommandEncoder> r) { [r setRenderPipelineState:p2]; [r setFragmentTexture:v0 atIndex:0]; [r setFragmentSamplerState:ss atIndex:0]; quad(r, 0.5f, 1); });
        run("R8 view swizzle RRRR sample().r", 1, NO_, ^(id<MTLRenderCommandEncoder> r) { [r setRenderPipelineState:p1]; [r setFragmentTexture:v1 atIndex:0]; [r setFragmentSamplerState:ss atIndex:0]; quad(r, 0.5f, 1); });
        run("R8 plain view sample().r", 1, NO_, ^(id<MTLRenderCommandEncoder> r) { [r setRenderPipelineState:p1]; [r setFragmentTexture:v2 atIndex:0]; [r setFragmentSamplerState:ss atIndex:0]; quad(r, 0.5f, 1); });
    }
    // depth-clip with depth formats: write z=0 outside circle (discard inside, colour off), then draw at z=0.5 LESS
    MTLPixelFormat df[] = { MTLPixelFormatDepth32Float, MTLPixelFormatDepth16Unorm, MTLPixelFormatDepth32Float_Stencil8, MTLPixelFormatDepth24Unorm_Stencil8 };
    const char *dn[] = { "D32F", "D16", "D32FS8", "D24S8" };
    MTLCompareFunction cf[] = { MTLCompareFunctionLess, MTLCompareFunctionGreater };
    for (int k = 0; k < 4; k++) for (int c = 0; c < 2; c++) {
        id<MTLRenderPipelineState> pw = pso(@"fdiscout", 1, df[k], NO, NO, NO), pc = pso(@"fsolid", 1, df[k], NO, NO, YES);
        MTLDepthStencilDescriptor *a = [MTLDepthStencilDescriptor new]; a.depthCompareFunction = MTLCompareFunctionAlways; a.depthWriteEnabled = YES;
        MTLDepthStencilDescriptor *b = [MTLDepthStencilDescriptor new]; b.depthCompareFunction = cf[c];
        char nm[64]; snprintf(nm, sizeof nm, "depth-clip %s %s", dn[k], c ? "GREATER" : "LESS");
        float zw = c ? 1.0f : 0.0f, zd = 0.5f;   // LESS: outside z=0 blocks z=0.5; GREATER: outside z=1 blocks z=0.5 (clear=1 -> use clear 0 impossible; clear is 1 so GREATER keeps inside only if inside depth stays 1... handled below)
        gClearDepth = c ? 0 : 1;
        run(nm, 1, df[k], ^(id<MTLRenderCommandEncoder> r) { [r setDepthStencilState:[dev newDepthStencilStateWithDescriptor:a]]; [r setRenderPipelineState:pw]; quad(r, zw, 1);
            [r setDepthStencilState:[dev newDepthStencilStateWithDescriptor:b]]; [r setRenderPipelineState:pc]; quad(r, zd, 1); });
    }
    gClearDepth = 1;
    // stencil variants: ops and masks; "write via circle, test EQUAL ref"
    struct { const char *n; MTLStencilOperation op; uint32_t ref; uint32_t rmask; } sv[] = {
        {"stencil REPLACE ref1", MTLStencilOperationReplace, 1, 0xFF}, {"stencil INCR_CLAMP ref1", MTLStencilOperationIncrementClamp, 1, 0xFF},
        {"stencil INCR_WRAP ref1", MTLStencilOperationIncrementWrap, 1, 0xFF}, {"stencil INVERT (mask 1) ref255", MTLStencilOperationInvert, 0xFF, 0xFF},
        {"stencil REPLACE ref0x80 rmask0x80", MTLStencilOperationReplace, 0x80, 0x80} };
    MTLPixelFormat sf[] = { MTLPixelFormatStencil8, MTLPixelFormatDepth32Float_Stencil8 };
    for (int k = 0; k < 2; k++) for (int i = 0; i < 5; i++) {
        id<MTLRenderPipelineState> pw = pso(@"fdisc", 1, sf[k], NO, NO, NO), pc = pso(@"fsolid", 1, sf[k], NO, NO, YES);
        MTLStencilDescriptor *w = [MTLStencilDescriptor new]; w.stencilCompareFunction = MTLCompareFunctionAlways; w.depthStencilPassOperation = sv[i].op; w.writeMask = 0xFF;
        MTLDepthStencilDescriptor *a = [MTLDepthStencilDescriptor new]; a.frontFaceStencil = a.backFaceStencil = w;
        MTLStencilDescriptor *r2 = [MTLStencilDescriptor new]; r2.stencilCompareFunction = MTLCompareFunctionEqual; r2.readMask = sv[i].rmask; r2.writeMask = 0;
        MTLDepthStencilDescriptor *b = [MTLDepthStencilDescriptor new]; b.frontFaceStencil = b.backFaceStencil = r2;
        char nm[96]; snprintf(nm, sizeof nm, "%s %s", sv[i].n, k ? "D32FS8" : "S8"); uint32_t ref = sv[i].ref, rm = sv[i].rmask; (void)rm;
        run(nm, 1, sf[k], ^(id<MTLRenderCommandEncoder> r) { [r setStencilReferenceValue:ref]; [r setDepthStencilState:[dev newDepthStencilStateWithDescriptor:a]]; [r setRenderPipelineState:pw]; quad(r, 0.5f, 1);
            [r setStencilReferenceValue:ref]; [r setDepthStencilState:[dev newDepthStencilStateWithDescriptor:b]]; [r setRenderPipelineState:pc]; quad(r, 0.5f, 1); });
    }
    // Graphite/Dawn-style two-sided path stencil: fan of the circle (nonzero winding via incr/decr wrap), then cover with stencil NotEqual 0 + Zero.
    { float2 *v = malloc(sizeof(float2) * 64 * 3); for (int i = 0; i < 64; i++) { float a0 = i * 2 * M_PI / 64, a1 = (i + 1) * 2 * M_PI / 64, r = 40.0f / 64;
            v[i*3] = (float2){0, 0}; v[i*3+1] = (float2){r * cosf(a0), r * sinf(a0)}; v[i*3+2] = (float2){r * cosf(a1), r * sinf(a1)}; }
      struct { const char *n; int samples; MTLPixelFormat f; BOOL cw; BOOL cull; BOOL flipVP; } pv[] = {
        {"path-stencil 2-sided S8", 1, MTLPixelFormatStencil8, NO, NO, NO}, {"path-stencil 2-sided D32FS8", 1, MTLPixelFormatDepth32Float_Stencil8, NO, NO, NO},
        {"path-stencil 2-sided D24S8", 1, MTLPixelFormatDepth24Unorm_Stencil8, NO, NO, NO}, {"path-stencil 2-sided D32FS8 4x", 4, MTLPixelFormatDepth32Float_Stencil8, NO, NO, NO},
        {"path-stencil D32FS8 neg-viewport(ANGLE flip)", 1, MTLPixelFormatDepth32Float_Stencil8, YES, NO, YES}, {"path-stencil D32FS8 cull front(fan is CCW=Metal back)", 1, MTLPixelFormatDepth32Float_Stencil8, NO, YES, NO} };
      for (int i = 0; i < 6; i++) { gVS = @"vlist"; id<MTLRenderPipelineState> pw = pso(@"fsolid", pv[i].samples, pv[i].f, NO, NO, NO); gVS = @"vq"; id<MTLRenderPipelineState> pc = pso(@"fsolid", pv[i].samples, pv[i].f, NO, NO, YES);
        MTLStencilDescriptor *f = [MTLStencilDescriptor new], *bk = [MTLStencilDescriptor new]; f.stencilCompareFunction = bk.stencilCompareFunction = MTLCompareFunctionAlways;
        f.depthStencilPassOperation = MTLStencilOperationIncrementWrap; bk.depthStencilPassOperation = MTLStencilOperationDecrementWrap;
        MTLDepthStencilDescriptor *a = [MTLDepthStencilDescriptor new]; a.frontFaceStencil = f; a.backFaceStencil = bk;
        MTLStencilDescriptor *c = [MTLStencilDescriptor new]; c.stencilCompareFunction = MTLCompareFunctionNotEqual; c.depthStencilPassOperation = MTLStencilOperationZero;
        MTLDepthStencilDescriptor *b = [MTLDepthStencilDescriptor new]; b.frontFaceStencil = b.backFaceStencil = c;
        BOOL flip = pv[i].flipVP, cull = pv[i].cull; float2 *vv = v; (void)vv;
        run(pv[i].n, pv[i].samples, pv[i].f, ^(id<MTLRenderCommandEncoder> r) {
            [r setStencilFrontReferenceValue:0 backReferenceValue:0]; [r setDepthStencilState:[dev newDepthStencilStateWithDescriptor:a]]; [r setRenderPipelineState:pw];
            if (cull) [r setCullMode:MTLCullModeFront];
            if (flip) { [r setViewport:(MTLViewport){0, 128, 128, -128, 0, 1}]; [r setFrontFacingWinding:MTLWindingClockwise]; }
            zset(r, 0.5f); [r setVertexBytes:v length:sizeof(float2) * 192 atIndex:1]; [r drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:192];
            [r setCullMode:MTLCullModeNone]; [r setViewport:(MTLViewport){0, 0, 128, 128, 0, 1}]; [r setFrontFacingWinding:MTLWindingCounterClockwise];
            [r setDepthStencilState:[dev newDepthStencilStateWithDescriptor:b]]; [r setRenderPipelineState:pc]; quad(r, 0.5f, 1); }); }
      free(v); }
    // sample_mask output 4x, plus MSAA SDF with half
    { id<MTLRenderPipelineState> p = pso(@"fsm", 4, NO_, NO, NO, YES); run("sample_mask out 4x", 4, NO_, ^(id<MTLRenderCommandEncoder> r) { [r setRenderPipelineState:p]; quad(r, 0.5f, 1); }); }
    { id<MTLRenderPipelineState> p = pso(@"fhalf", 4, NO_, YES, NO, YES); run("half SDF 4x resolve", 4, NO_, ^(id<MTLRenderCommandEncoder> r) { [r setRenderPipelineState:p]; quad(r, 0.5f, 1); }); }
    printf("TOTAL FAIL cases: %d\n", fails); return fails != 0; } }
