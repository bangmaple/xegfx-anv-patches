// carender: render CALayer trees with cornerRadius/masksToBounds into an offscreen MTLTexture with CARenderer (CoreAnimation's
// renderer running in THIS process on XeMTL, no WindowServer, no screen capture). Compares corner pixels. Tiny: 4 frames.
// build: clang -fobjc-arc -O1 -o carender carender.m -framework Foundation -framework QuartzCore -framework Metal -framework IOSurface -framework AppKit
#import <QuartzCore/QuartzCore.h>
#import <Metal/Metal.h>
#import <IOSurface/IOSurface.h>
#import <AppKit/AppKit.h>
static IOSurfaceRef blue_surface(int w, int h) {
    IOSurfaceRef s = IOSurfaceCreate((__bridge CFDictionaryRef)@{ (id)kIOSurfaceWidth: @(w), (id)kIOSurfaceHeight: @(h), (id)kIOSurfaceBytesPerElement: @4, (id)kIOSurfacePixelFormat: @((uint32_t)'BGRA') });
    IOSurfaceLock(s, 0, NULL); uint32_t *p = IOSurfaceGetBaseAddress(s); size_t row = IOSurfaceGetBytesPerRow(s) / 4;
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) p[y * row + x] = 0xff0000ffu; IOSurfaceUnlock(s, 0, NULL); return s; }
int main(void) { @autoreleasepool {
    id<MTLDevice> dev = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [dev newCommandQueue]; printf("device %s\n", dev.name.UTF8String);
    const int W = 440, H = 120; const char *names[] = { "color layer", "IOSurface contents", "IOSurface sublayer clipped", "continuous corner IOSurface", "shouldRasterize color", "CAShapeLayer mask on IOSurface" };
    int n = 6; int fails = 0;
    for (int mode = 0; mode < 2; mode++) {   // 0: one tree, 1: each layer alone
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:W * 2 height:H * 2 mipmapped:NO]; d.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead; d.storageMode = MTLStorageModePrivate;
    for (int only = (mode ? 0 : -1); only < (mode ? n : 0); only++) {
        id<MTLTexture> t = [dev newTextureWithDescriptor:d];
        CARenderer *r = [CARenderer rendererWithMTLTexture:t options:@{ kCARendererMetalCommandQueue: q }];
        CALayer *root = [CALayer layer]; root.frame = CGRectMake(0, 0, W, H); root.backgroundColor = CGColorGetConstantColor(kCGColorWhite); root.contentsScale = 2; root.geometryFlipped = NO;
        for (int i = 0; i < n * 0 + 6; i++) { if (only >= 0 && i != only) continue;
            CALayer *l = [CALayer layer]; l.frame = CGRectMake(10 + i * 70, 10, 60, 60); l.cornerRadius = 30; l.masksToBounds = YES; l.contentsScale = 2;
            CGColorRef blue = CGColorCreateGenericRGB(0, 0, 1, 1);
            if (i == 0) l.backgroundColor = blue; else if (i == 1) l.contents = (__bridge id)blue_surface(120, 120);
            else if (i == 2) { CALayer *c = [CALayer layer]; c.frame = l.bounds; c.contents = (__bridge id)blue_surface(120, 120); [l addSublayer:c]; }
            else if (i == 3) { l.contents = (__bridge id)blue_surface(120, 120); l.cornerCurve = kCACornerCurveContinuous; }
            else if (i == 4) { l.backgroundColor = blue; l.shouldRasterize = YES; l.rasterizationScale = 2; }
            else { l.masksToBounds = NO; l.contents = (__bridge id)blue_surface(120, 120); CAShapeLayer *m = [CAShapeLayer layer]; m.frame = l.bounds; m.path = CGPathCreateWithEllipseInRect(l.bounds, NULL); m.fillColor = CGColorGetConstantColor(kCGColorBlack); l.mask = m; }
            CGColorRelease(blue); [root addSublayer:l]; }
        r.layer = root; r.bounds = CGRectMake(0, 0, W, H);
        [CATransaction flush];
        [r beginFrameAtTime:CACurrentMediaTime() timeStamp:NULL]; [r addUpdateRect:CGRectMake(0, 0, W, H)]; [r render]; [r endFrame];
        id<MTLCommandBuffer> cb = [q commandBuffer]; [cb commit]; [cb waitUntilCompleted];
        id<MTLBuffer> b = [dev newBufferWithLength:W * 2 * H * 2 * 4 options:MTLResourceStorageModeShared]; cb = [q commandBuffer]; id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
        [be copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(W*2,H*2,1) toBuffer:b destinationOffset:0 destinationBytesPerRow:W*8 destinationBytesPerImage:W*8*H*2]; [be endEncoding]; [cb commit]; [cb waitUntilCompleted];
        const uint8_t *p = b.contents;
        if (mode == 0) { for (int y = 0; y < H * 2; y += 8) { for (int x = 0; x < W * 2; x += 8) { const uint8_t *c = p + (y * W * 2 + x) * 4; putchar(c[0] > 200 && c[1] < 80 && c[2] < 80 ? 'B' : (c[0] > 200 && c[1] > 200 && c[2] > 200 ? '.' : (c[0]+c[1]+c[2] < 60 ? '#' : '?'))); } putchar(10); } }
        for (int i = 0; i < 6; i++) { if (only >= 0 && i != only) continue;
            // layer is 60x60 pt at x=10+70i, y=10 (y direction unknown; both rows symmetric about the layer, check corner & centre) -> pixel coords x2
            int x0 = (10 + i * 70), cx = x0 + 30, cy1 = 40, cy2 = H - 40;
            int cornerBlue = 0, centreBlue = 0; for (int yy = 0; yy < 2; yy++) { int cy = yy ? cy2 : cy1; const uint8_t *c = p + (cy * W * 2 + cx) * 4; if (c[0] > 200 && c[1] < 60 && c[2] < 60) centreBlue = 1;
                const uint8_t *k = p + ((cy - 26) * W * 2 + (x0 + 3)) * 4; if (k[0] > 200 && k[1] < 60 && k[2] < 60) cornerBlue = 1; }
            printf("%-5s %-32s centre blue %d  corner-5px blue %d  => %s\n", mode ? "alone" : "tree", names[i], centreBlue, cornerBlue, cornerBlue ? "SQUARE (bug)" : (centreBlue ? "round ok" : "layer not drawn")); if (cornerBlue || !centreBlue) fails++; }
    } }
    printf("TOTAL bad: %d\n", fails); return fails != 0; } }
