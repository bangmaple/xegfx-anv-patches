// seeds.c: does XGDR selector 14 (ro, rw lock counts, accel 0.1.31) show "locked now"? Own IOSurface only, no GPU work.
#include <IOKit/IOKitLib.h>
#include <IOSurface/IOSurface.h>
#include <CoreFoundation/CoreFoundation.h>
#include <stdio.h>
static io_connect_t c;
static void q(IOSurfaceRef s, const char *tag) {
    uint64_t in = IOSurfaceGetID(s), out[2] = {0}; uint32_t n = 2;
    kern_return_t r = IOConnectCallScalarMethod(c, 14, &in, 1, out, &n);
    printf("%-22s rc=0x%x ro=%llu rw=%llu\n", tag, r, out[0], out[1]);
}
int main(void) {
    io_service_t sv = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("NMXAccel"));
    if (!sv || IOServiceOpen(sv, mach_task_self(), 0x58474452u, &c)) { printf("open failed\n"); return 1; }
    int w = 64, h = 64, bpe = 4;
    CFMutableDictionaryRef d = CFDictionaryCreateMutable(0, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFNumberRef nw = CFNumberCreate(0, kCFNumberIntType, &w), nh = CFNumberCreate(0, kCFNumberIntType, &h), nb = CFNumberCreate(0, kCFNumberIntType, &bpe);
    CFDictionarySetValue(d, kIOSurfaceWidth, nw); CFDictionarySetValue(d, kIOSurfaceHeight, nh); CFDictionarySetValue(d, kIOSurfaceBytesPerElement, nb);
    IOSurfaceRef s = IOSurfaceCreate(d);
    q(s, "fresh");
    IOSurfaceLock(s, 0, NULL); q(s, "locked rw");
    IOSurfaceUnlock(s, 0, NULL); q(s, "unlocked");
    IOSurfaceLock(s, kIOSurfaceLockReadOnly, NULL); q(s, "locked ro");
    IOSurfaceLock(s, kIOSurfaceLockReadOnly, NULL); q(s, "locked ro x2");
    IOSurfaceUnlock(s, kIOSurfaceLockReadOnly, NULL); q(s, "ro unlock 1");
    IOSurfaceUnlock(s, kIOSurfaceLockReadOnly, NULL); q(s, "ro unlock 2");
    IOServiceClose(c); return 0;
}
