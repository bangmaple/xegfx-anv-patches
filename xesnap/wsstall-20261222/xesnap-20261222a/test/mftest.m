// mftest.m: offline install check of xesnap 20261222a markfirst in a plain process (no GPU work: device creation only).
// Run with DYLD_LIBRARY_PATH=<staged dir> so the plugin's weak link to /Library/GPUBundles/xemtl/xesnap.dylib binds the staged build.
#import <Metal/Metal.h>
#include <dlfcn.h>
#include <stdio.h>
#include <unistd.h>
int main(void) {
  @autoreleasepool {
    id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
    printf("device %s\n", dev.name.UTF8String);
    usleep(500000);
    Dl_info di; void *h = dlopen("xesnap.dylib", RTLD_NOLOAD);
    int (*st)(long *) = h ? (int (*)(long *))dlsym(h, "xesnap_markfirst_status") : NULL;
    if (st && dladdr((void *)st, &di)) printf("xesnap image %s\n", di.dli_fname);
    if (!st) { printf("staged xesnap not loaded (xesnap_markfirst_status missing)\n"); return 2; }
    long o[8]; int r = st(o);
    printf("markfirst %s: holds.ids %ld holds.seqs %ld _parts %#lx _nextPart %#lx part.surfaces %#lx _surf %#lx marks_key %s ws_lock %s\n",
           r ? "INSTALLED" : "not installed", o[0], o[1], o[2], o[3], o[4], o[5], o[6] ? "found" : "missing", o[7] ? "found" : "missing");
    return r ? 0 : 1;
  }
}
