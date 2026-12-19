// surfroots K N: keep K IOSurface-backed MTLTextures alive (K distinct IOSurfaces), then time N rounds of
// "new texture on a fresh IOSurface + release" (what Chrome does for shared images). XeMTL's nvmtl_roots_add keeps one
// entry per IOSurface and sweeps ALL entries on every add once there are more than 4096.
// GB_DRIVER=<XeMTLDriver> tests a driver file without installing it.
#import "xemtl_load.h"
#import <IOSurface/IOSurface.h>
#include <mach/mach_time.h>
static IOSurfaceRef surf(int w, int h) {
  NSDictionary *p = @{ (id)kIOSurfaceWidth: @(w), (id)kIOSurfaceHeight: @(h), (id)kIOSurfaceBytesPerElement: @4,
                       (id)kIOSurfacePixelFormat: @((uint32_t)'BGRA') };
  return IOSurfaceCreate((__bridge CFDictionaryRef)p);
}
int main(int argc, char **argv) {
  @autoreleasepool {
    int K = argc > 1 ? atoi(argv[1]) : 5000, N = argc > 2 ? atoi(argv[2]) : 500;
    id<MTLDevice> d = xemtl_device();
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:64 height:64 mipmapped:NO];
    td.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget; td.storageMode = MTLStorageModeShared;
    NSMutableArray *keep = [NSMutableArray array]; NSMutableArray *ks = [NSMutableArray array];
    for (int i = 0; i < K; i++) { @autoreleasepool { IOSurfaceRef s = surf(64, 64); id t = [d newTextureWithDescriptor:td iosurface:s plane:0];
      if (!t) { printf("texture %d failed\n", i); return 1; } [keep addObject:t]; [ks addObject:(__bridge id)s]; CFRelease(s); } }
    mach_timebase_info_data_t tb; mach_timebase_info(&tb);
    double tot = 0, mx = 0;
    for (int i = 0; i < N; i++) { @autoreleasepool {
      IOSurfaceRef s = surf(64, 64);
      uint64_t a = mach_absolute_time(); id t = [d newTextureWithDescriptor:td iosurface:s plane:0]; uint64_t b = mach_absolute_time();
      double us = (b - a) * tb.numer / tb.denom / 1000.0; tot += us; if (us > mx) mx = us; (void)t; CFRelease(s); } }
    printf("surfroots K=%d live surface textures: newTextureWithDescriptor:iosurface: avg %.1f us, max %.1f us (%d calls)\n", K, tot / N, mx, N);
  }
  return 0;
}
