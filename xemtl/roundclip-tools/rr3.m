// rr3: port of the REAL Chrome Dawn/Graphite analytic-RRect fragment (aircache/174f333b...ll) incl. the 2x2 matrix helper
// with out-pointer, and the analytic clip (SSBO f1,f2,f3 per draw). One 128x128 frame, one draw. Variant A: shape solid
// (perPixelControl.x>0) so only the analytic clip rounds the corners. Variant B: shape rrect path.
#import <Metal/Metal.h>
#import "xemtl_load.h"
static const char *S = "#include <metal_stdlib>\nusing namespace metal;\n"
"struct SSBO { float4 f0; float4 f1; float4 f2; float4 f3; };\n"
"struct U { float4 a; float4 b; uint c; };\n"
"struct VO { float4 p [[position]]; uint idx [[flat]]; float4 col [[center_no_perspective]]; float4 l2; float4 l3; float4 l4 ; float4 l5; float4 l6; float2 r [[flat]]; float2 ctl [[flat]]; };\n"
"struct VU { float4 col; float4 l2; float4 l3; float4 l4; float4 l5; float4 l6; float2 r; float2 ctl; float4 box; };\n"
"vertex VO vs(uint v [[vertex_id]], uint inst [[instance_id]], constant VU &u [[buffer(0)]]) { float2 t = float2((v & 1) ? 1.0 : 0.0, (v & 2) ? 1.0 : 0.0); float2 px = t * 128.0; VO o; o.p = float4(t*2.0-1.0, 0, 1); o.p.y = -o.p.y; o.idx = inst; o.col = u.col;\n"
"  o.l2 = u.l2; o.l3 = float4(px.x - u.box.x, px.y - u.box.y, u.box.z - px.x, u.box.w - px.y); o.l4 = u.l4; o.l5 = u.l5; o.l6 = u.l6; o.r = u.r; o.ctl = u.ctl; return o; }\n"
"void corner(thread float2 *out, float2x2 m, float2 v3, float2 v4, float2 v5, float2 v6) {\n"
"  float2 sub = v6 - v4;\n"
"  if (all(sub > 0.0)) {\n"
"    bool a = all(v6 > 0.0); bool b = (v3.x > 0.0) && (v3.y < 0.0);\n"
"    if (a || b) { float2 mul = sub * v5; float2 add = v6 * v6 + float2(v3.x * v3.x); float2 dv = 1.0 / add; float2 m14 = dv * mul;\n"
"      float2 t = float2(dot(m14, m[0]), dot(m14, m[1])); float r = rsqrt(dot(t, t)); float m21 = (r * 0.5) * (dot(mul, m14) - 1.0);\n"
"      float m24 = v6.x * v3.x * dv.x * r; float s25 = m24 - m21; float f = -(m21 + m24);\n"
"      float sel = (v6.x - v3.x) <= 0.0 ? 1.0 : f; *out = fmin(*out, float2(s25, sel)); }\n"
"    else if (v3.y == 0.0) { float2 t = float2(dot(v5, m[0]), dot(v5, m[1])); float s = sub.x + sub.y; float s37 = v3.x - s; float m40 = rsqrt(dot(t, t)) * s37; (*out).x = fmin((*out).x, m40); }\n"
"  } }\n"
"fragment float4 fs(VO i [[stage_in]], const device SSBO *ssbo [[buffer(1)]], constant U &uni [[buffer(2)]]) {\n"
"  float4 c0 = i.p; float4 c2 = i.col, c3 = i.l2, c4 = i.l3, c5 = i.l4, c6 = i.l5; float2 c7 = i.r, c8 = i.ctl; float4 v37;\n"
"  if (c8.x > 0.0) v37 = float4(1.0);\n"
"  else if (c8.y > 1.0) { float mn = fmin(fmin(c4.x, c4.y), fmin(c4.z, c4.w)); float w = c0.w; float m8 = (c8.y - 1.0) * w; v37 = float4(saturate(((m8 * -0.5 + 1.0) + mn * w) * m8)); }\n"
"  else { float inv = 1.0 / c0.w; float2 A = c3.xy * inv, B = c3.zw * inv; float2x2 M = float2x2(A, B);\n"
"    float2 r0 = float2(A.x, B.x), r1 = float2(A.y, B.y); float2 il = float2(rsqrt(dot(r0, r0)), rsqrt(dot(r1, r1)));\n"
"    float2 mm = fmin(c4.xy, c4.zw); float2 m37 = (mm + c7.x) * il; float2 v48 = float2(fmin(m37.x, m37.y), -1.0); float v49, v50;\n"
"    if (c8.x > -0.9) { float2 a46 = c4.xy + c4.zw; float2 m50 = il * (a46 + 2.0 * c7.x); float a29 = fmin(fmin(m50.x, m50.y), 1.0); v50 = 1.0 - a29 * 0.5; v49 = a29; }\n"
"    else { float2 m60 = il * (c7.x * 2.0); float2 s61 = m60 - m37; v48.y = -fmax(s61.x, s61.y);\n"
"      if (c7.x > 0.0) { float mn = fmin(m60.x, m60.y); float2 sel = select(float2(mn), m60, s61 >= -0.5); float a = saturate(fmax(sel.x, sel.y)); v49 = a; v50 = 1.0 - a * 0.5; } else { v49 = 1.0; v50 = 1.0; } }\n"
"    float2 t1 = v48; corner(&t1, M, c7, c4.xy, float2(-1.0, -1.0), float2(c5.x, c6.x));\n"
"    float2 t2 = t1; corner(&t2, M, c7, float2(c4.z, c4.y), float2(1.0, -1.0), float2(c5.y, c6.y));\n"
"    float2 t3 = t2; corner(&t3, M, c7, c4.zw, float2(1.0, 1.0), float2(c5.z, c6.z));\n"
"    float2 t4 = t3; corner(&t4, M, c7, float2(c4.x, c4.w), float2(-1.0, 1.0), float2(c5.w, c6.w));\n"
"    float f = fmin(fmin(c8.y, 0.0) * c0.w + t4.x, -t4.y) + v50; v37 = float4(saturate(f * v49)); }\n"
"  float4 d1 = ssbo[i.idx].f1, d2 = ssbo[i.idx].f2, d3 = ssbo[i.idx].f3; float4 q = c0 - uni.a;\n"
"  float2 p = d1.xy * q.x + d1.zw * q.y; float4 s122 = fabs(d3) - 1.0;\n"
"  float4 s127 = p.xxxx - float4(d2.x, d2.z, d2.z, d2.x) + s122 * float4(-1, 1, 1, -1);\n"
"  float4 s132 = p.yyyy - float4(d2.y, d2.y, d2.w, d2.w) + s122 * float4(-1, -1, 1, 1);\n"
"  bool4 v = bool4(s127.x >= 0 || s132.x >= 0, s127.y <= 0 || s132.y >= 0, s127.z <= 0 || s132.z <= 0, s127.w >= 0 || s132.w <= 0);\n"
"  float4 sg = sign(d3); float m120 = (sg.y + sg.z) * 0.5;\n"
"  float4 e78 = select(s127, float4(-0.5, 0, 0.5, 0), v), e79 = select(s132, float4(0, -0.5, 0, -0.5), v);\n"
"  float4 a174 = e78 * d1.x + e79 * d1.y, a181 = e78 * d1.z + e79 * d1.w; float4 a184 = fabs(a181) + fabs(a174);\n"
"  float4 s190 = s122 * s122 - (e78 * e78 + e79 * e79);\n"
"  float4 s199 = float4(p.x, p.y, d2.z, d2.w) - float4(d2.x, d2.y, p.x, p.y);\n"
"  float4 e83 = select(s190, s199, v); float4 cv = saturate(e83 * 0.5 / a184 + 0.5);\n"
"  float cc = cv.y * sg.x * cv.x * cv.z * cv.w + m120;\n"
"  return v37 * c2 * cc; }\n";
typedef struct { float col[4], l2[4], l3[4], l4[4], l5[4], l6[4], r[2], ctl[2], box[4]; } VU;
static int run(id<MTLDevice> dev, id<MTLCommandQueue> q, id<MTLRenderPipelineState> ps, const char *name, VU vu, const float *d3v, int base, int count, int *outFail) {
  MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:128 height:128 mipmapped:NO]; td.usage = MTLTextureUsageRenderTarget; td.storageMode = MTLStorageModePrivate;
  id<MTLTexture> t = [dev newTextureWithDescriptor:td]; float ssbo[32] = {0,0,0,0, 1,0,0,1, 24,24,104,104, d3v[0],d3v[1],d3v[2],d3v[3],   0,0,0,0, 1,0,0,1, 0,0,128,128, 1,1,-1,1}; float uni[12] = {0};
  MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor]; rp.colorAttachments[0].texture = t; rp.colorAttachments[0].loadAction = MTLLoadActionClear; rp.colorAttachments[0].clearColor = MTLClearColorMake(1,1,1,1); rp.colorAttachments[0].storeAction = MTLStoreActionStore;
  id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> r = [cb renderCommandEncoderWithDescriptor:rp];
  [r setRenderPipelineState:ps]; [r setVertexBytes:&vu length:sizeof vu atIndex:0]; [r setFragmentBytes:ssbo length:sizeof ssbo atIndex:1]; [r setFragmentBytes:uni length:sizeof uni atIndex:2];
  [r drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4 instanceCount:count baseInstance:base]; [r endEncoding];
  id<MTLBuffer> b = [dev newBufferWithLength:65536 options:MTLResourceStorageModeShared]; id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
  [be copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(128,128,1) toBuffer:b destinationOffset:0 destinationBytesPerRow:512 destinationBytesPerImage:65536]; [be endEncoding];
  [cb commit]; [cb waitUntilCompleted]; if (cb.error) { puts(cb.error.description.UTF8String); return 1; }
  const uint8_t *p = b.contents; int blueCnt = 0, cornerBlue = 0;
  for (int y = 0; y < 128; y++) for (int x = 0; x < 128; x++) { const uint8_t *px = p + (y*128+x)*4; if (px[0] > 200 && px[1] < 60 && px[2] < 60) { blueCnt++; if (x < 30 && y < 30) cornerBlue++; } }
  const uint8_t *cn = p + (26*128+26)*4, *ce = p + (64*128+64)*4;
  printf("%-34s blue px %5d (square 80x80=6400, circle r40=5026), blue in top-left 30x30: %d, px(26,26)=%u,%u,%u,%u centre=%u,%u,%u,%u\n", name, blueCnt, cornerBlue, cn[0],cn[1],cn[2],cn[3], ce[0],ce[1],ce[2],ce[3]);
  for (int y = 16; y < 112; y += 6) { for (int x = 16; x < 112; x += 3) { const uint8_t *px = p + (y*128+x)*4; putchar(px[0]>200&&px[1]<60?'B':(px[1]>200?'.':'?')); } putchar(10); }
  return 0; }
int main(void) { @autoreleasepool {
  id<MTLDevice> dev = xemtl_device(); id<MTLCommandQueue> q = [dev newCommandQueue]; NSError *e;
  id<MTLLibrary> lib = [dev newLibraryWithSource:[NSString stringWithUTF8String:S] options:nil error:&e]; if (!lib) { puts(e.description.UTF8String); return 2; }
  MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new]; d.vertexFunction = [lib newFunctionWithName:@"vs"]; d.fragmentFunction = [lib newFunctionWithName:@"fs"];
  MTLRenderPipelineColorAttachmentDescriptor *c = d.colorAttachments[0]; c.pixelFormat = MTLPixelFormatBGRA8Unorm; c.blendingEnabled = YES; c.sourceRGBBlendFactor = c.sourceAlphaBlendFactor = MTLBlendFactorOne; c.destinationRGBBlendFactor = c.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
  id<MTLRenderPipelineState> ps = [dev newRenderPipelineStateWithDescriptor:d error:&e]; if (!ps) { puts(e.description.UTF8String); return 2; }
  VU a = { {0,0,1,1}, {1,0,0,1}, {1,0,0,1}, {0,0,0,0}, {1,1,1,1}, {1,1,1,1}, {40,40}, {1,0}, {24,24,104,104} };   // A: shape solid, clip rrect radius 40
  int f = 0; float c1[4] = {41,41,-41,41};
  run(dev, q, ps, "inst0 base0 count1 (ref circle)", a, c1, 0, 1, &f);
  run(dev, q, ps, "inst0 base1 count1 (ssbo[1]: full rect)", a, c1, 1, 1, &f);
  run(dev, q, ps, "base0 count2 (inst1 overdraws full)", a, c1, 0, 2, &f);
}}
