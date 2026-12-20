// rr4: REAL Graphite analytic-rrect vertex function v_23 (verbatim from Chrome's Dawn MSL cache, GraphiteDawnCache) run as a
// compute probe on XeMTL: dynamic corner index (dyn: runtime uint, via ptr-to-float4 [i]) vs constant index (stat: switch with
// literal indices, folded by the Apple compiler). Any mismatch = XeMTL miscompiles dynamic vector indexing. One tiny dispatch.
#import <Metal/Metal.h>
#import "xemtl_load.h"
int main(int argc, char **argv) { @autoreleasepool {
  NSString *src = [NSString stringWithContentsOfFile:[NSString stringWithUTF8String:argv[1]] encoding:NSUTF8StringEncoding error:nil];
  NSRange r = [src rangeOfString:@"vertex tint_struct_7 dawn_entry_point"]; src = [src substringToIndex:r.location];
  NSString *call = @"v_23(%@, float2(0,1), float2(1,1), cw, 0.0, xr, yr, bnd, ctr, 0.5, float3x3(float3(1,0,0), float3(0,1,0), float3(0,0,1)), &o35, &o36, &o37, &o38, &o39, &o40, &o41)";
  NSString *k = [NSString stringWithFormat:@"\nstruct Out { float4 pos; float4 a35, a36, a37, a38; float2 a39, a40, a41, pad; };\n"
   "static Out run(uint i, constant float4 *in) { float cw = in[4].x; float4 xr = in[0], yr = in[1], bnd = in[2], ctr = in[3]; float4 o35, o36, o37, o38; float2 o39, o40, o41; Out o;\n"
   "  o.pos = %@; o.a35 = o35; o.a36 = o36; o.a37 = o37; o.a38 = o38; o.a39 = o39; o.a40 = o40; o.a41 = o41; o.pad = 0; return o; }\n"
   "kernel void kdyn(constant float4 *in [[buffer(0)]], device Out *out [[buffer(1)]], uint g [[thread_position_in_grid]]) { out[g] = run(g, in); }\n"
   "kernel void kstat(constant float4 *in [[buffer(0)]], device Out *out [[buffer(1)]], uint g [[thread_position_in_grid]]) { switch (g) { case 0: out[g] = run(0u, in); break; case 1: out[g] = run(1u, in); break; case 2: out[g] = run(2u, in); break; default: out[g] = run(3u, in); } }\n", [NSString stringWithFormat:call, @"i"]];
  // run() needs the index as a parameter and the literal for kstat: inline via specialised copy
  NSString *k2 = [k stringByReplacingOccurrencesOfString:@"static Out run(uint i," withString:@"template<uint N> static Out runc(constant float4 *in) { uint i = N; return run(i, in); }\nstatic Out run(uint i,"];
  (void)k2;
  id<MTLDevice> dev = xemtl_device(); id<MTLCommandQueue> q = [dev newCommandQueue]; NSError *e;
  id<MTLLibrary> lib = [dev newLibraryWithSource:[src stringByAppendingString:k] options:nil error:&e]; if (!lib) { puts(e.description.UTF8String); return 2; }
  float in[5][4] = {{40,40,40,40},{40,40,40,40},{24,24,104,104},{0,0,-1,-1},{0,0,0,0}};
  id<MTLBuffer> ib = [dev newBufferWithBytes:in length:sizeof in options:0]; id<MTLBuffer> ob[2];
  for (int p = 0; p < 2; p++) { ob[p] = [dev newBufferWithLength:4*64 options:0]; memset(ob[p].contents, 0, 512);
    id<MTLComputePipelineState> ps = [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:p ? @"kstat" : @"kdyn"] error:&e]; if (!ps) { puts(e.description.UTF8String); return 2; }
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> c = [cb computeCommandEncoder]; [c setComputePipelineState:ps]; [c setBuffer:ib offset:0 atIndex:0]; [c setBuffer:ob[p] offset:0 atIndex:1];
    [c dispatchThreads:MTLSizeMake(4,1,1) threadsPerThreadgroup:MTLSizeMake(4,1,1)]; [c endEncoding]; [cb commit]; [cb waitUntilCompleted]; if (cb.error) { puts(cb.error.description.UTF8String); return 2; } }
  const float *d = ob[0].contents, *s = ob[1].contents; int bad = 0;
  for (int i = 0; i < 4; i++) { printf("corner %d pos %7.2f %7.2f %7.2f %7.2f | edges %7.2f %7.2f %7.2f %7.2f\n", i, d[i*32], d[i*32+1], d[i*32+2], d[i*32+3], d[i*32+8], d[i*32+9], d[i*32+10], d[i*32+11]);
    for (int j = 0; j < 28; j++) if (fabsf(d[i*32+j] - s[i*32+j]) > 1e-3f) { bad++; printf("  MISMATCH corner %d field %d dyn %g stat %g\n", i, j, d[i*32+j], s[i*32+j]); } }
  printf("dyn-vs-const-index mismatches: %d\n", bad); }}
