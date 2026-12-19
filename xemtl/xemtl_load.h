// GB_DRIVER=/path/to/XeMTLDriver: make the Metal device from that copy of the driver instead of the installed one,
// so a patched driver can be tested in a fresh process before it is installed. Unset: MTLCreateSystemDefaultDevice().
#import <Metal/Metal.h>
#import <IOKit/IOKitLib.h>
#import <objc/message.h>
#import <dlfcn.h>
static id<MTLDevice> xemtl_device(void) {
    const char *drv = getenv("GB_DRIVER");
    if (!drv || !*drv) return MTLCreateSystemDefaultDevice();
    if (!dlopen(drv, RTLD_NOW | RTLD_LOCAL)) { printf("GB_DRIVER: dlopen failed: %s\n", dlerror()); exit(3); }
    Class c = NSClassFromString(@"XeMTLDevice");
    io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("NMXAccel"));
    if (!c || !s) { printf("GB_DRIVER: no XeMTLDevice class or NMXAccel service\n"); exit(3); }
    Dl_info di; if (dladdr((__bridge void *)c, &di)) printf("driver loaded from %s\n", di.dli_fname);
    id d = ((id (*)(id, SEL, uint32_t))objc_msgSend)([c alloc], sel_registerName("initWithAcceleratorPort:"), s);
    return d;
}
