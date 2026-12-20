// rr7: clip-space positions of a captured 4-vertex strip draw through its real Dawn vertex fn (buffers 2 and 30 only).
// usage: rr7 <drawdir> <kpos.metal> <baseInstance>
#import <Metal/Metal.h>
#import "xemtl_load.h"
static NSString *src(const char *p) { NSData *d = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:p]]; NSString *s = [[NSString alloc] initWithData:d encoding:NSISOLatin1StringEncoding]; NSRange r = [s rangeOfString:@"}" options:NSBackwardsSearch]; return [s substringToIndex:r.location + 1]; }
int main(int argc, char **argv) { @autoreleasepool { NSError *e; id<MTLDevice> dev = xemtl_device(); id<MTLCommandQueue> q = [dev newCommandQueue]; NSString *dd = [NSString stringWithUTF8String:argv[1]];
  NSData *v2 = [NSData dataWithContentsOfFile:[dd stringByAppendingString:@"/v2.bin"]], *vb = [NSData dataWithContentsOfFile:[dd stringByAppendingString:@"/vb30.bin"]]; int BI = atoi(argv[3]);
  id<MTLLibrary> kl = [dev newLibraryWithSource:src(argv[2]) options:nil error:&e]; if (!kl) { puts(e.description.UTF8String); return 2; }
  id<MTLComputePipelineState> kp = [dev newComputePipelineStateWithFunction:[kl newFunctionWithName:@"kpos"] error:&e]; if (!kp) { puts(e.description.UTF8String); return 2; }
  uint32_t ids[4][2]; for (int i = 0; i < 4; i++) { ids[i][0] = i; ids[i][1] = BI; }
  id<MTLBuffer> bo = [dev newBufferWithLength:64 options:0]; id<MTLBuffer> b2 = [dev newBufferWithBytes:v2.bytes length:v2.length options:0];
  id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> c = [cb computeCommandEncoder]; [c setComputePipelineState:kp]; [c setBuffer:b2 offset:0 atIndex:2]; for (int k = 1; k <= 3; k += 2) { NSData *x = [NSData dataWithContentsOfFile:[dd stringByAppendingFormat:@"/v%d.bin", k]]; if (x) [c setBuffer:[dev newBufferWithBytes:x.bytes length:x.length options:0] offset:0 atIndex:k]; } [c setBytes:vb.bytes length:vb.length atIndex:30]; [c setBuffer:bo offset:0 atIndex:8]; [c setBytes:ids length:sizeof ids atIndex:9];
  [c dispatchThreads:MTLSizeMake(4,1,1) threadsPerThreadgroup:MTLSizeMake(4,1,1)]; [c endEncoding]; [cb commit]; [cb waitUntilCompleted]; const float (*P)[4] = bo.contents;
  for (int i = 0; i < 4; i++) printf("v%d %9.4f %9.4f %9.5f %9.4f  -> px %7.1f %7.1f\n", i, P[i][0], P[i][1], P[i][2], P[i][3], (P[i][0]/P[i][3]*.5f+.5f)*2432, (.5f-P[i][1]/P[i][3]*.5f)*544); }}
