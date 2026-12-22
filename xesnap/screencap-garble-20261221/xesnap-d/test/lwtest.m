// lwtest.m: non-WindowServer check of xesnap 20261221d lockwait. Locks an IOSurface read-only, clears it to a colour with
// one Metal render pass (tiny, single draw-free pass), reads it under the lock right after commit returns.
#import <Metal/Metal.h>
#import <IOSurface/IOSurface.h>
#include <dlfcn.h>
#include <stdio.h>
int main(int argc, char **argv) {
  @autoreleasepool {
    int ro = argc > 1 && argv[1][0] == 'r';
    id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
    printf("device %s\n", dev.name.UTF8String);
    void *h = dlopen("/Library/GPUBundles/xemtl/xesnap.dylib", RTLD_NOLOAD);
    int (*st)(unsigned long *) = h ? (int (*)(unsigned long *))dlsym(h, "xesnap_status") : NULL;
    NSDictionary *p = @{(id)kIOSurfaceWidth:@1024, (id)kIOSurfaceHeight:@600, (id)kIOSurfaceBytesPerElement:@4, (id)kIOSurfacePixelFormat:@((uint32_t)'BGRA')};
    IOSurfaceRef s = IOSurfaceCreate((__bridge CFDictionaryRef)p);
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:1024 height:600 mipmapped:NO];
    td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead; td.storageMode = MTLStorageModeShared;
    id<MTLTexture> t = [dev newTextureWithDescriptor:td iosurface:s plane:0];
    id<MTLCommandQueue> q = [dev newCommandQueue];
    int bad = 0;
    for (int i = 0; i < 5; i++) {
      if (ro) IOSurfaceLock(s, kIOSurfaceLockReadOnly, NULL);
      MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
      rp.colorAttachments[0].texture = t; rp.colorAttachments[0].loadAction = MTLLoadActionClear;
      rp.colorAttachments[0].storeAction = MTLStoreActionStore; rp.colorAttachments[0].clearColor = MTLClearColorMake(0, (i & 1), 1, 1);
      id<MTLCommandBuffer> cb = [q commandBuffer];
      [[cb renderCommandEncoderWithDescriptor:rp] endEncoding];
      [cb commit];
      long stat = cb.status;
      if (!ro) IOSurfaceLock(s, kIOSurfaceLockReadOnly, NULL);
      uint32_t px = ((uint32_t *)IOSurfaceGetBaseAddress(s))[1024 * 599 + 1023];
      IOSurfaceUnlock(s, kIOSurfaceLockReadOnly, NULL);
      [cb waitUntilCompleted];
      uint32_t want = (i & 1) ? 0xff00ffffu : 0xff0000ffu;
      if (px != want) bad++;
      printf("pass %d: status right after commit %ld, last px %08x (want %08x)\n", i, stat, px, want);
    }
    unsigned long o[4] = {0}; printf("mismatches %d\nxesnap loaded %d status %d\n", bad, h != NULL, st ? st(o) : -99);
  }
  return 0;
}
