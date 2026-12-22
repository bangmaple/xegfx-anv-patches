// xemtl-barrier-snap-20261222a = 20261221f + markfirst (wsstall-20261222, see the markfirst block: the worker releases a page-off surface's mark before it
// takes the surface's monitor, so the powait stall per commit is gone); 20261221f = 20261221d + powait (screencap-garble-20261221, see the powait block; 20261221e earlymark removed: WindowServer freezes); 20261221d = 20261221c + lockwait. (gpu-perf-c): DEFAULT MODE = in-pass barrier, no copies. A pass that samples its own target gets a pipeline barrier
// (nvmtl_vk_cmd_barrier: render-target cache flush + texture cache invalidate + stall) before every draw that follows a draw, which is what
// Mesa ANV needs for a feedback loop. The snapshot machinery below is kept as the fallback (touch /private/tmp/xemtl-self-sample-snapshot or
// /Library/GPUBundles/xemtl/self-sample-snapshot). Older description follows. (gpu-perf-b): 20261221 + dirty-rect tracking: draws record the scissor they can touch, a barrier/refresh
// with no draw since the last refresh is skipped, otherwise only the dirty rectangle is copied into the snapshot (the snapshot is
// coherent with the target at the last refresh, so target == snapshot outside the rectangle). Counter file /private/tmp/xesnap-stats.<proc>.<pid>.
// Companion dylib for the installed XeMTLDriver (4079b75a lineage). Ports WTLIntelGfx 3d35d48 + 6290196 + 02ca433
// (WindowServer sampling its own render target must read a coherent copy) without touching the plugin's code bytes:
// ObjC method replacement plus a side table (associated objects), offsets verified at load, self-disabling on mismatch.
//  - renderCommandEncoderWithDescriptor: after the original: if the target already has a snapshot and the pass loads,
//    copy target -> snapshot before the pass begins (6290196).
//  - setFragmentTexture:atIndex: sampling the pass's own target: make the snapshot current (pass not begun: copy;
//    begun and plain: end pass, copy, resume with LOAD, as 02ca433 does) and bind the snapshot (6290196).
//  - textureBarrier / memoryBarrierWithScope: with RenderTargets scope refresh the snapshot (02ca433).
// Kill switch (default ON): /Library/GPUBundles/xemtl/disable-barrier-snap or /private/tmp/xemtl-barrier-snap-off.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <mach-o/dyld.h>
#import <dlfcn.h>
#import <unistd.h>
#import <string.h>
#import <stdatomic.h>
#import <time.h>
#import <fcntl.h>
#import <stdio.h>
#import <IOKit/IOKitLib.h>
#import <IOSurface/IOSurface.h>

const char xemtl_barrier_snap_marker[] = "xemtl-barrier-snap-20261222a";
const char xemtl_markfirst_marker[] = "xemtl-markfirst-20261222a: the execution worker releases a landed page-off mark before nvmtlTryPoCurrent takes the surface monitor; commit waits only for an earlier page-off command buffer into the same surface";
const char xemtl_powait_marker[] = "xemtl-powait-20261221f: WindowServer commit into a page-off surface returns once completed, so a CPU lock pages off with no pending marks (earlymark removed: lock-under-mutex cycle)";
const char xemtl_lockwait_marker[] = "xemtl-lockwait-20261221f: WindowServer commit into a CPU-locked IOSurface waits until completed";

typedef __unsafe_unretained id UID;
#define IVP(o, off, T) (*(T *)(void *)((char *)(__bridge void *)(o) + (off)))
static long oCb, oTarget, oBegun, oPs, oPass, oVisBuf, oVisActive, oResolve, oPassSamples, oPassDepth;
static long oHasSC, oSc, oParent, oViewParent, oBaseLevel, oBaseSlice;
static const long kCmdbufC = 0x18, kInRp = 0x674, kPassLoad = 0x218;
static const uint32_t kLoadAll = 0x3ffu;

typedef int (*copy_image_fn)(void *c, void *src, uint32_t sl, uint32_t sz, void *dst, uint32_t dl, uint32_t dz, uint32_t w, uint32_t h);
typedef int (*end_render_fn)(void *c);
typedef void (*barrier_fn)(void *c);
static barrier_fn pBar; static _Atomic unsigned long gSelfBar, gSelfEnc;
static copy_image_fn pCopy; static end_render_fn pEnd;
static IMP oRce, oSft, oTb, oMb;
static volatile int gInstalled, gDisabledReason;
static _Atomic unsigned long gRefresh, gPassCopy, gBind, gFail, gEnc, gSkip;
static _Atomic unsigned long gBarSkip, gPartial, gFullRef, gPxPart, gPxFull, gDraws, gSplitSample, gSplitBar;
static int gTrack;   // 1: every draw-like method of the encoder is wrapped, so "no draw since the last refresh" and the dirty rect can be trusted

// dirty: bounding box (x0,y0,x1,y1) of what draws since the snapshot was last made current may have written; dirtyAny=NO: nothing
@interface XSState : NSObject { @public BOOL plain, load, dirtyAny, self; id snap; uint32_t dx0, dy0, dx1, dy1; } @end
@implementation XSState @end
// per root texture: its snapshot and how many more pass starts still copy into it (set to kHot by every bind, so a target that stops
// being self-sampled costs at most kHot more full-target copies instead of one per pass for ever)
@interface XSRoot : NSObject { @public id snap; _Atomic int hot; } @end
@implementation XSRoot @end
static const int kHot = 4;

static BOOL enabled(void) {
    static _Atomic long last; static _Atomic int cached = 1;
    long now = (long)time(NULL);
    if (now != atomic_load(&last)) {
        atomic_store(&cached, !(access("/Library/GPUBundles/xemtl/disable-barrier-snap", F_OK) == 0 || access("/private/tmp/xemtl-barrier-snap-off", F_OK) == 0));
        atomic_store(&last, now);
    }
    return atomic_load(&cached);
}
static BOOL snapMode(void) {   // fallback to the copy-based snapshot: explicit file, or no barrier entry point
    static _Atomic long last; static _Atomic int cached = 0;
    long now = (long)time(NULL);
    if (now != atomic_load(&last)) {
        atomic_store(&cached, !pBar || access("/Library/GPUBundles/xemtl/self-sample-snapshot", F_OK) == 0 || access("/private/tmp/xemtl-self-sample-snapshot", F_OK) == 0);
        atomic_store(&last, now);
    }
    return atomic_load(&cached);
}
static id rootOf(id t) { id p = IVP(t, oParent, UID); return p ?: t; }
static NSMapTable *snapMap(void) {
    static NSMapTable *m; static dispatch_once_t once;
    dispatch_once(&once, ^{ m = [NSMapTable weakToStrongObjectsMapTable]; });
    return m;
}
static XSRoot *snapFor(id root, BOOL make) {
    NSMapTable *m = snapMap(); XSRoot *s;
    @synchronized (m) { s = [m objectForKey:root]; }
    if (s || !make) return s;
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:[(id<MTLTexture>)root pixelFormat]
        width:[(id<MTLTexture>)root width] height:[(id<MTLTexture>)root height] mipmapped:NO];
    td.usage = MTLTextureUsageShaderRead; td.storageMode = MTLStorageModePrivate;
    id t = [[(id<MTLTexture>)root device] newTextureWithDescriptor:td];
    if (!t) return nil;
    XSRoot *n = [XSRoot new]; n->snap = t;
    @synchronized (m) { XSRoot *o = [m objectForKey:root]; if (o) s = o; else { [m setObject:n forKey:root]; s = n; } }
    return s;
}
static void *nviOf(id t) { return ((void *(*)(id, SEL))objc_msgSend)(t, sel_registerName("nvi")); }
static int copyRootToSnap(id enc, id root, id snap) {
    void *c = (char *)IVP(enc, oCb, void *) + kCmdbufC;
    return pCopy(c, nviOf(root), 0, 0, nviOf(snap), 0, 0, (uint32_t)[(id<MTLTexture>)root width], (uint32_t)[(id<MTLTexture>)root height]);
}
static BOOL isViewOrOdd(id t) { return IVP(t, oParent, UID) || IVP(t, oViewParent, UID) || IVP(t, oBaseLevel, uint32_t) || IVP(t, oBaseSlice, uint32_t); }

static char kState;
// ---- draw tracking: wrap every void draw/dispatch/executeCommands method of the encoder with a register-preserving trampoline ----
typedef struct { SEL sel; IMP imp; } DrawEnt;
static DrawEnt gDrawTab[96]; static int gNDraw;
__attribute__((used, noinline)) static IMP noteDraw(id self, SEL cmd) {
    IMP imp = NULL;
    for (int i = 0; i < gNDraw; i++) if (gDrawTab[i].sel == cmd) { imp = gDrawTab[i].imp; break; }
    XSState *st = objc_getAssociatedObject(self, &kState);
    if (st) {
        atomic_fetch_add(&gDraws, 1);
        if (st->self && st->dirtyAny && pBar && IVP(self, oBegun, uint8_t)) {   // this pass samples its own target and an earlier draw wrote it
            void *c = (char *)IVP(self, oCb, void *) + kCmdbufC;
            if (*(unsigned *)((char *)c + kInRp)) { pBar(c); atomic_fetch_add(&gSelfBar, 1); st->dirtyAny = NO; }
        }
        uint32_t w = (uint32_t)[(id<MTLTexture>)IVP(self, oTarget, UID) width], h = (uint32_t)[(id<MTLTexture>)IVP(self, oTarget, UID) height];
        uint32_t x0 = 0, y0 = 0, x1 = w, y1 = h;
        if (IVP(self, oHasSC, uint8_t)) {   // a draw cannot write outside its scissor
            uint32_t *sc = (uint32_t *)((char *)(__bridge void *)self + oSc);
            x0 = sc[0] < w ? sc[0] : w; y0 = sc[1] < h ? sc[1] : h;
            x1 = (uint64_t)sc[0] + sc[2] < w ? sc[0] + sc[2] : w; y1 = (uint64_t)sc[1] + sc[3] < h ? sc[1] + sc[3] : h;
        }
        if (!strncmp(sel_getName(cmd), "dispatch", 8) || !strncmp(sel_getName(cmd), "executeCommands", 15)) { x0 = y0 = 0; x1 = w; y1 = h; }   // not bounded by the scissor
        if (x1 > x0 && y1 > y0) {
            if (!st->dirtyAny) { st->dirtyAny = YES; st->dx0 = x0; st->dy0 = y0; st->dx1 = x1; st->dy1 = y1; }
            else { if (x0 < st->dx0) st->dx0 = x0; if (y0 < st->dy0) st->dy0 = y0; if (x1 > st->dx1) st->dx1 = x1; if (y1 > st->dy1) st->dy1 = y1; }
        }
    }
    return imp;
}
__attribute__((naked, used)) static void drawTramp(void) {
    __asm__ volatile(
        "pushq %rdi\n pushq %rsi\n pushq %rdx\n pushq %rcx\n pushq %r8\n pushq %r9\n subq $8, %rsp\n"
        "callq _noteDraw\n"
        "addq $8, %rsp\n movq %rax, %r11\n popq %r9\n popq %r8\n popq %rcx\n popq %rdx\n popq %rsi\n popq %rdi\n"
        "jmpq *%r11\n");
}

// make st->snap current for this encoder; YES if the snapshot can be read
static BOOL refresh(id enc, XSState *st, id root, id snap, BOOL barrier) {
    if (!st || !snap || isViewOrOdd(root)) return NO;
    id<MTLTexture> r = (id<MTLTexture>)root, s = (id<MTLTexture>)snap;
    if (r.pixelFormat != s.pixelFormat || r.width != s.width || r.height != s.height || r.sampleCount > 1 || r.arrayLength > 1 || r.mipmapLevelCount > 1) return NO;
    if (!IVP(enc, oBegun, uint8_t)) {
        if (!st->load) return NO;                       // a clear pass: nothing to copy
        if (copyRootToSnap(enc, root, snap)) { atomic_fetch_add(&gFail, 1); return NO; }
        st->dirtyAny = NO; atomic_fetch_add(&gRefresh, 1); atomic_fetch_add(&gFullRef, 1); atomic_fetch_add(&gPxFull, (unsigned long)r.width * r.height); return YES;
    }
    void *c = (char *)IVP(enc, oCb, void *) + kCmdbufC;
    id ps = IVP(enc, oPs, UID);
    BOOL plain = st->plain && ps && !IVP(enc, oResolve, UID) && IVP(enc, oPassSamples, uint32_t) <= 1 && !IVP(enc, oPassDepth, int)
        && !IVP(enc, oVisBuf, void *) && !IVP(enc, oVisActive, uint8_t) && *(unsigned *)((char *)c + kInRp);
    if (!plain) return NO;
    // a barrier with the snapshot already current for this encoder and no draw since: nothing to copy, no pass split
    BOOL incr = barrier && gTrack && st->snap == snap;
    if (incr && !st->dirtyAny) { atomic_fetch_add(&gBarSkip, 1); return YES; }
    pEnd(c); IVP(enc, oBegun, uint8_t) = 0;
    int rc;
    if (incr) {   // only the rectangle the draws since the last refresh could have written
        uint32_t x0 = st->dx0, y0 = st->dy0, w = st->dx1 - st->dx0, h = st->dy1 - st->dy0;
        rc = pCopy((char *)IVP(enc, oCb, void *) + kCmdbufC, nviOf(root), x0, y0, nviOf(snap), x0, y0, w, h);
        atomic_fetch_add(&gPartial, 1); atomic_fetch_add(&gPxPart, (unsigned long)w * h); atomic_fetch_add(&gSplitBar, 1);
    } else { rc = copyRootToSnap(enc, root, snap); atomic_fetch_add(&gFullRef, 1); atomic_fetch_add(&gPxFull, (unsigned long)r.width * r.height); atomic_fetch_add(&gSplitSample, 1); }
    st->dirtyAny = NO;
    uint32_t *load = (uint32_t *)((char *)(__bridge void *)enc + oPass + kPassLoad); uint32_t keep = *load;
    *load |= kLoadAll;
    ((void (*)(id, SEL, id))objc_msgSend)(enc, sel_registerName("setRenderPipelineState:"), ps);   // begins the pass again with LOAD
    *load = keep;
    if (rc || !IVP(enc, oBegun, uint8_t)) { atomic_fetch_add(&gFail, 1); return NO; }
    atomic_fetch_add(&gRefresh, 1); return YES;
}

static void report(void);
static long ivarOff(Class c, const char *n);
// ---- lockwait (screencap-garble-20261221, 20261221e) -------------------------------------------------------------------
// WindowServer locks a screenshot surface (read-only) BEFORE it draws it and reads it under that lock once the composite
// command buffer's commit returns. In WindowServer the plugin returns at "scheduled" (kernel-wait mode: only the display
// flip waits for the GPU), and for a page-off surface the private copy -> pages writeback ("copied out now", because the
// accelerator refuses a current mark on a locked surface) runs later on the completion thread, before completion is
// signalled. WindowServer then read zeros for the rows not yet copied (black top band of random height). Contract restored
// here: a WindowServer command buffer that renders into an IOSurface which is CPU-locked at commit does not return from
// commit until it has completed (its completed handlers run after the surface writeback). The lock state comes from
// XeGfxAccel selector 14 (read-only / write lock counts, 0.1.31+); an older accelerator answers no and nothing changes.
// Kill switch: /Library/GPUBundles/xemtl/disable-lockwait or /private/tmp/xemtl-lockwait-off (re-read once a second).
static IMP oCommit;
static char kLW;
// ---- powait (screencap-garble-20261221, 20261221f; replaces 20261221e earlymark) ----------------------------------
// 20261221d measured live: WindowServer locks its screenshot surface after commit returns and before the GPU completes.
// A page-off surface (XeMTL private Tile4 copy) gets the accelerator's device cache made current only at completion
// (nvmtlSurfaceOutDirtied: -> nvmtl_vk_po_current); a CPU lock in between found stale pages -> black top band.
// 20261221e marked the copy current at commit (earlymark). That left a current cache with marks still pending: a CPU
// lock then entered IOSurface::lockSurface -> synchronize_device_caches -> nvXePoControl -> nvXePoPageoff, which waits
// (nvSurfWaitComplete, up to x13_ms = 1000) for the marks WHILE holding the surface mutex and, for a plugin-internal lock,
// the texture's @synchronized monitor (nvmtlSurfaceIn). The plugin's execution worker releases the marks only after
// nvmtl_ws_part_landed -> nvmtlTryPoCurrent, which needs that same monitor (and nvmtlSurfaceOutDirtied's own
// IOSurfaceLock needs the mutex) -> the wait could end only at the 1000 ms timeout: WindowServer froze 1-3 s.
// Sampled 2026-12-21 (freeze-pageoff-20261221/capture2): worker in nvmtlTryPoCurrent -> objc_sync_enter, WindowServer
// main thread in nvmtlSurfaceIn -> IOSurfaceClientLock; xemtl.log "ws late ... released 1008.7 ms (GPU done +10.8)".
// Contract restored: the plugin makes a page-off copy current only at completion, after its marks are released, and
// nothing here changes that. Instead, a WindowServer command buffer that renders into a page-off surface returns from
// commit only once it has completed (completed handler, bounded 500 ms): the writeback and the current mark have landed
// before WindowServer can lock the surface, so the lock pages the composited pixels off with no pending marks -- no
// wait under the mutex, no cycle. About 1% of WindowServer command buffers render into a page-off surface.
// Never waits on the plugin's own queues (label nvmtl.*). Kill switch: /Library/GPUBundles/xemtl/disable-powait or
// /private/tmp/xemtl-powait-off (re-read once a second).
typedef id (*po_root_fn)(uint32_t);
typedef int (*po_current_fn)(uint32_t);
static po_root_fn pPoRoot;
static po_current_fn pPoCurrent;   // 20261222a: called at commit (earlymark) only while markfirst is active
static long oPo = -1;
static _Atomic unsigned long gPwCbs, gPwPo, gPwWaits, gPwTimeouts, gPwUs, gPwUsMax, gPwNotPo, gPwSkipQ;
// declared stopgap, not the fix: a powait completion that does not come within 500 ms three times means a command buffer
// waits for something WindowServer does after commit; powait then stays off in this process (logged) instead of stalling
static volatile int gPwTripped;
static BOOL pwActive(void) {
    static int on = -1; static _Atomic long last;
    if (on < 0) { const char *pn = getprogname(); const char *any = getenv("XESNAP_LOCKWAIT_ANYPROC");
        on = (pn && !strcmp(pn, "WindowServer")) || (any && any[0] == '1'); }
    if (!on || !pPoRoot || oPo < 0 || gPwTripped) return NO;
    static volatile int off;
    long now = (long)time(NULL), l = atomic_load(&last);
    if (now != l && atomic_compare_exchange_strong(&last, &l, now))
        off = !access("/Library/GPUBundles/xemtl/disable-powait", F_OK) || !access("/private/tmp/xemtl-powait-off", F_OK);
    return !off;
}
// YES if one of the command buffer's render targets is a surface the plugin holds as a page-off private copy
static BOOL pwRendersPo(NSSet *ids, NSMutableArray<NSNumber *> *poSids) {
    if (!ids.count || !pwActive()) return NO;
    atomic_fetch_add(&gPwCbs, 1);
    BOOL po = NO;
    @autoreleasepool {
        for (NSNumber *n in ids) {
            id r = pPoRoot(n.unsignedIntValue);
            if (r && *(volatile BOOL *)((char *)(__bridge void *)r + oPo)) { po = YES; [poSids addObject:n]; }
        }
    }
    if (!po) { atomic_fetch_add(&gPwNotPo, 1); return NO; }
    const char *q = dispatch_queue_get_label(DISPATCH_CURRENT_QUEUE_LABEL);
    if (q && !strncmp(q, "nvmtl", 5)) { atomic_fetch_add(&gPwSkipQ, 1); return NO; }
    atomic_fetch_add(&gPwPo, 1);
    return YES;
}
static _Atomic unsigned long gLwCbs, gLwChecks, gLwLocked, gLwWaits, gLwTimeouts, gLwUs, gLwUsMax, gLwNoAccel;
static int gLwState;          // 0 untried, 1 connected, -1 unavailable (no accelerator connection or no selector 14)
static io_connect_t gLwConn;
static BOOL lwActive(void) {
    static int on = -1; static _Atomic long last;
    if (on < 0) { const char *pn = getprogname(); const char *any = getenv("XESNAP_LOCKWAIT_ANYPROC");
        on = (pn && !strcmp(pn, "WindowServer")) || (any && any[0] == '1'); }
    if (!on || gLwState < 0) return NO;
    static volatile int off;
    long now = (long)time(NULL), l = atomic_load(&last);
    if (now != l && atomic_compare_exchange_strong(&last, &l, now))
        off = !access("/Library/GPUBundles/xemtl/disable-lockwait", F_OK) || !access("/private/tmp/xemtl-lockwait-off", F_OK);
    return !off;
}
static BOOL lwConnect(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        io_service_t sv = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("NMXAccel"));
        if (sv && IOServiceOpen(sv, mach_task_self(), 0x58474452u /* 'XGDR' */, &gLwConn) == KERN_SUCCESS) gLwState = 1;
        else { gLwState = -1; atomic_fetch_add(&gLwNoAccel, 1); }
        if (sv) IOObjectRelease(sv);
    });
    return gLwState > 0;
}
// 1 locked, 0 not locked (or surface not found), -1 the accelerator has no selector 14 (feature off for the process)
static int lwLocked(uint32_t sid) {
    // test only, never in WindowServer: XESNAP_LOCKWAIT_TEST_LOCKED=1 treats every render-target surface as locked, so the
    // wait path can be checked in a test process on an accelerator without selector 14
    static int force = -1;
    if (force < 0) { const char *e = getenv("XESNAP_LOCKWAIT_TEST_LOCKED"), *pn = getprogname(); force = e && e[0] == '1' && !(pn && !strcmp(pn, "WindowServer")); }
    if (force) { atomic_fetch_add(&gLwChecks, 1); return 1; }
    if (!lwConnect()) return -1;
    uint64_t in = sid, out[2] = { 0, 0 }; uint32_t n = 2;
    kern_return_t r = IOConnectCallScalarMethod(gLwConn, 14, &in, 1, out, &n);
    atomic_fetch_add(&gLwChecks, 1);
    if (r == kIOReturnNotFound) return 0;
    if (r != KERN_SUCCESS || n != 2) { gLwState = -1; atomic_fetch_add(&gLwNoAccel, 1); NSLog(@"xemtl-lockwait-20261221f: accelerator selector 14 answered 0x%x -- off", r); return -1; }
    return (out[0] || out[1]) ? 1 : 0;
}
static uint32_t surfIdOf(id t) {
    if (!t) return 0;
    if (oParent > 0) t = rootOf(t);
    if (![t respondsToSelector:@selector(iosurface)]) return 0;
    IOSurfaceRef s = (__bridge IOSurfaceRef)((id (*)(id, SEL))objc_msgSend)(t, @selector(iosurface));
    return s ? IOSurfaceGetID(s) : 0;
}
// renderCommandEncoderWithDescriptor: remembers the IOSurfaces this command buffer renders into
static void lwNoteTargets(id cb, MTLRenderPassDescriptor *d) {
    if (!lwActive() && !pwActive()) return;
    @try {
        NSMutableSet *ids = nil;
        for (NSUInteger i = 0; i < 8; i++) {
            uint32_t sid = surfIdOf([d.colorAttachments objectAtIndexedSubscript:i].texture);
            if (!sid) continue;
            if (!ids) { ids = objc_getAssociatedObject(cb, &kLW); if (!ids) { ids = [NSMutableSet new]; objc_setAssociatedObject(cb, &kLW, ids, OBJC_ASSOCIATION_RETAIN_NONATOMIC); } }
            [ids addObject:@(sid)];
        }
    } @catch (id x) { atomic_fetch_add(&gFail, 1); }
}
// ---- markfirst (wsstall-20261222, 20261222a) -------------------------------------------------------------------------
// Root cause of the powait stall (20261221f: ~36 waits/s, ~20 ms each, max 247 ms, all on WindowServer's main thread).
// powait existed because of a lock-order cycle in the plugin:
//   locker:  nvmtlSurfaceIn: objc_sync_enter(surface monitor) -> IOSurfaceLock -> IOSurface::lockSurface (surface mutex)
//            -> synchronize_device_caches -> nvXePoControl -> nvXePoPageoff -> nvSurfWaitComplete: waits (<=1000 ms)
//            for the surface's pending marks
//   worker:  nvmtlAdvancePart -> nvmtl_ws_part_landed: FIRST nvmtlTryPoCurrent for every surface of the landed part
//            (objc_sync_enter(the same monitor); selector 5 takes the surface lock), and only AFTER that loop
//            _nvmtl_ws_release -> selector 13 op 0 releases the part's marks
// The mark of work the GPU has already finished waits behind a monitor its waiter holds. The violated contract is "a
// mark is released once its GPU work has landed, independent of CPU locks". It is restored here: inside
// nvmtlAdvancePart, the replacement of -[XeMTLTexture nvmtlTryPoCurrent] first releases this command buffer's mark for a
// page-off surface (selector 13 op 0 with the command buffer's exact seq, the same call _nvmtl_ws_release makes later;
// the kernel's release is idempotent per seq, so the later call is a no-op), then runs the original. Same rule as the
// plugin: no release while a later part of the same command buffer still writes the surface; never seq 0 (that would
// release other command buffers' marks). The plugin's own bookkeeping (holds.ids, late notes, deferred lists) is untouched.
// With that, a lock that comes before completion waits only for GPU time, so:
//  - the commit-time wait (powait) goes; the copy is made current at commit again (20261221e earlymark), so a lock before
//    completion pages off the composited pixels (no black band) and waits for the GPU only;
//  - one leftover cycle is closed by ordering: a second page-off command buffer into the same surface committed while the
//    first has not completed could hold a mark the worker reaches only after the first's nvmtlSurfaceOut (which needs the
//    surface lock). Commit therefore waits for an EARLIER page-off command buffer into the same surface (normally already
//    done: one frame apart). Counted as gate waits.
// Everything resolved by name and checked at load (ivar offsets, local symbols of XeMTLDriver); any mismatch or kill switch
// (/Library/GPUBundles/xemtl/disable-markfirst or /private/tmp/xemtl-markfirst-off, re-read once a second) falls back to
// 20261221f's powait exactly.
#import <mach-o/loader.h>
#import <mach-o/nlist.h>
#import <os/lock.h>
static IMP oAdv, oTry;
static const void *gMarksKey;          // &_nvmtl_ws_marks_key (associated-object key of XeMTLSurfaceHolds on a command buffer)
static void **gWsLockP;                  // &_nvmtl_ws_lock.lock (the monitor _nvmtl_ws_release mutates holds under)
static long oHoldIds = -1, oHoldSeqs = -1, oParts = -1, oNextPart = -1, oPartSurf = -1, oSurf = -1;
static Class gPartCls;
static __thread void *tAdvCb;         // command buffer in nvmtlAdvancePart on this thread (not retained: the caller holds it)
static _Atomic unsigned long gMfCalls, gMfRel, gMfNotPo, gMfNoHold, gMfNoSeq, gMfLater, gMfErr, gMfEarly, gMfEarlyRef, gMfGateW, gMfGateTo, gMfGateUs, gMfGateMax;
static int gMfReady;                   // 1 hooks installed and every offset/symbol verified
static void *localSym(const char *img, const char *name) {
    for (uint32_t i = 0, n = _dyld_image_count(); i < n; i++) {
        const char *p = _dyld_get_image_name(i);
        if (!p || !strstr(p, img)) continue;
        const struct mach_header_64 *mh = (const void *)_dyld_get_image_header(i);
        const intptr_t slide = _dyld_get_image_vmaddr_slide(i);
        if (!mh || mh->magic != MH_MAGIC_64) return NULL;
        const struct load_command *lc = (const void *)(mh + 1);
        const struct segment_command_64 *le = NULL; const struct symtab_command *st = NULL;
        for (uint32_t k = 0; k < mh->ncmds; k++, lc = (const void *)((const char *)lc + lc->cmdsize)) {
            if (lc->cmd == LC_SEGMENT_64 && !strcmp(((const struct segment_command_64 *)lc)->segname, "__LINKEDIT")) le = (const void *)lc;
            else if (lc->cmd == LC_SYMTAB) st = (const void *)lc;
        }
        if (!le || !st) return NULL;
        const char *base = (const char *)(le->vmaddr + slide - le->fileoff);
        const struct nlist_64 *sy = (const void *)(base + st->symoff); const char *strs = base + st->stroff;
        for (uint32_t k = 0; k < st->nsyms; k++) {
            if ((sy[k].n_type & N_STAB) || (sy[k].n_type & N_TYPE) != N_SECT) continue;
            const uint32_t sx = sy[k].n_un.n_strx;
            if (sx < st->strsize && !strcmp(strs + sx, name)) return (void *)(sy[k].n_value + slide);
        }
        return NULL;
    }
    return NULL;
}
static BOOL mfActive(void) {
    if (!gMfReady || !pwActive()) return NO;   // pwActive: WindowServer only, powait prerequisites present, not tripped
    static volatile int off; static _Atomic long last;
    long now = (long)time(NULL), l = atomic_load(&last);
    if (now != l && atomic_compare_exchange_strong(&last, &l, now))
        off = !access("/Library/GPUBundles/xemtl/disable-markfirst", F_OK) || !access("/private/tmp/xemtl-markfirst-off", F_OK);
    return !off;
}
static uint32_t rootSid(id t, BOOL *po) {
    id r = rootOf(t);
    if (po) *po = IVP(r, oPo, uint8_t) != 0;
    IOSurfaceRef s = IVP(r, oSurf, IOSurfaceRef);
    return s ? IOSurfaceGetID(s) : 0;
}
// the plugin's rule (nvmtl_ws_part_landed): a surface written again by a later part of the command buffer keeps its mark
static BOOL laterPartWrites(id cb, uint32_t sid) {
    NSArray *parts = IVP(cb, oParts, UID);
    const NSUInteger next = IVP(cb, oNextPart, NSUInteger);
    for (NSUInteger j = next + 1; j < parts.count; j++) {
        id part = parts[j];
        if (![part isKindOfClass:gPartCls]) continue;
        for (id t in (id<NSFastEnumeration>)IVP(part, oPartSurf, UID)) if (rootSid(t, NULL) == sid) return YES;
    }
    return NO;
}
static void mfRelease(id cb, id tex) {
    atomic_fetch_add(&gMfCalls, 1);
    @try {
        BOOL po = NO; const uint32_t sid = rootSid(tex, &po);
        if (!sid || !po) { atomic_fetch_add(&gMfNotPo, 1); return; }
        id holds = objc_getAssociatedObject(cb, gMarksKey);
        id lk = gWsLockP ? (__bridge id)*gWsLockP : nil;
        if (!holds || !lk) { atomic_fetch_add(&gMfNoHold, 1); return; }
        unsigned seq = 0; BOOL held = NO;
        @synchronized (lk) {
            id ids = IVP(holds, oHoldIds, UID), seqs = IVP(holds, oHoldSeqs, UID);
            held = [ids containsObject:@(sid)];
            if (held && seqs) seq = [[(NSDictionary *)seqs objectForKeyedSubscript:@(sid)] unsignedIntValue];
        }
        if (!held) { atomic_fetch_add(&gMfNoHold, 1); return; }
        if (!seq) { atomic_fetch_add(&gMfNoSeq, 1); return; }    // seq 0 means "every mark of the surface": never from here
        if (laterPartWrites(cb, sid)) { atomic_fetch_add(&gMfLater, 1); return; }
        if (!lwConnect()) { atomic_fetch_add(&gMfErr, 1); return; }
        uint64_t in[4] = { sid, 0, 0, seq }, out[2] = { 0, 0 }; uint32_t n = 2;
        const kern_return_t r = IOConnectCallScalarMethod(gLwConn, 13, in, 4, out, &n);
        atomic_fetch_add(r == KERN_SUCCESS ? &gMfRel : &gMfErr, 1);
    } @catch (id x) { atomic_fetch_add(&gMfErr, 1); }
}
static BOOL w_adv(id self, SEL _cmd) {
    void *prev = tAdvCb; tAdvCb = (__bridge void *)self;
    const BOOL r = ((BOOL (*)(id, SEL))oAdv)(self, _cmd);
    tAdvCb = prev;
    return r;
}
static BOOL w_try(id self, SEL _cmd) {
    void *cb = tAdvCb;
    if (cb && mfActive()) mfRelease((__bridge id)cb, self);
    return ((BOOL (*)(id, SEL))oTry)(self, _cmd);
}
static void mfInstall(Class C, Class T) {
    gPartCls = objc_getClass("XeMTLSubmissionPart"); Class H = objc_getClass("XeMTLSurfaceHolds");
    oHoldIds = ivarOff(H, "ids"); oHoldSeqs = ivarOff(H, "seqs"); oParts = ivarOff(C, "_parts"); oNextPart = ivarOff(C, "_nextPart");
    oPartSurf = ivarOff(gPartCls, "surfaces"); oSurf = ivarOff(T, "_surf");
    gMarksKey = localSym("/XeMTLDriver.bundle/Contents/MacOS/XeMTLDriver", "_nvmtl_ws_marks_key");
    gWsLockP = (void **)localSym("/XeMTLDriver.bundle/Contents/MacOS/XeMTLDriver", "_nvmtl_ws_lock.lock");
    Method ma = class_getInstanceMethod(C, sel_registerName("nvmtlAdvancePart"));
    Method mt = class_getInstanceMethod(T, sel_registerName("nvmtlTryPoCurrent"));
    // both methods are BOOL (void) -- runtime encoding c16@0:8; offsets as disassembled in XeMTLDriver 64186577 (nvmtl_ws_part_landed, _nvmtl_ws_release, nvmtlTryPoCurrent)
    if (!gPartCls || !H || oHoldIds != 8 || oHoldSeqs != 64 || oParts != 0x2388 || oNextPart != 0x2398 || oPartSurf != 0x2288
        || oSurf != 0xc8 || oPo != 0x24c || oParent != 0x108 || !gMarksKey || !gWsLockP || !ma || !mt || !pPoRoot || !pPoCurrent
        || strcmp(method_getTypeEncoding(ma), "c16@0:8") || strcmp(method_getTypeEncoding(mt), "c16@0:8")) {
        NSLog(@"xemtl-markfirst-20261222a: not installed (holds %ld/%ld parts %ld next %ld psurf %ld surf %ld key %p lock %p adv %s try %s po %ld parent %ld) -- powait stays",
              oHoldIds, oHoldSeqs, oParts, oNextPart, oPartSurf, oSurf, gMarksKey, gWsLockP, ma ? method_getTypeEncoding(ma) : "-",
              mt ? method_getTypeEncoding(mt) : "-", oPo, oParent);
        return;
    }
    oAdv = method_setImplementation(ma, (IMP)w_adv); oTry = method_setImplementation(mt, (IMP)w_try);
    gMfReady = 1;
}
// commit of a command buffer that renders into page-off surfaces (markfirst on): wait for an earlier page-off command
// buffer into the same surfaces, then commit, then mark the copies current (earlymark)
static os_unfair_lock gGateLk = OS_UNFAIR_LOCK_INIT;
static NSMutableDictionary<NSNumber *, dispatch_group_t> *gGates;
static void mfCommit(id self, SEL _cmd, NSArray<NSNumber *> *sids) {
    NSMutableArray<dispatch_group_t> *gs = [NSMutableArray arrayWithCapacity:sids.count];
    os_unfair_lock_lock(&gGateLk);
    if (!gGates) gGates = [NSMutableDictionary new];
    for (NSNumber *n in sids) { dispatch_group_t g = gGates[n]; if (!g) { g = dispatch_group_create(); gGates[n] = g; } [gs addObject:g]; }
    os_unfair_lock_unlock(&gGateLk);
    const uint64_t t0 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW); BOOL waited = NO, to = NO;
    for (dispatch_group_t g in gs)
        if (dispatch_group_wait(g, DISPATCH_TIME_NOW)) { waited = YES; if (dispatch_group_wait(g, dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC))) to = YES; }
    if (waited) {
        unsigned long us = (unsigned long)((clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - t0) / 1000);
        atomic_fetch_add(to ? &gMfGateTo : &gMfGateW, 1); atomic_fetch_add(&gMfGateUs, us);
        unsigned long m = atomic_load(&gMfGateMax); while (us > m && !atomic_compare_exchange_weak(&gMfGateMax, &m, us)) {}
        if (to && atomic_load(&gMfGateTo) >= 3 && !gPwTripped) { gPwTripped = 1; NSLog(@"xemtl-markfirst-20261222a: 3 gate waits over 500 ms -- markfirst and powait off in this process"); }
    }
    for (dispatch_group_t g in gs) dispatch_group_enter(g);
    NSArray *held = [gs copy];
    [(id<MTLCommandBuffer>)self addCompletedHandler:^(id<MTLCommandBuffer> b) { for (dispatch_group_t g in held) dispatch_group_leave(g); }];
    ((void (*)(id, SEL))oCommit)(self, _cmd);
    for (NSNumber *n in sids) atomic_fetch_add(pPoCurrent(n.unsignedIntValue) ? &gMfEarly : &gMfEarlyRef, 1);
    report();
}
static void w_commit(id self, SEL _cmd) {
    const BOOL lw = lwActive();
    const BOOL pw = pwActive();
    NSSet *ids = (lw || pw) ? objc_getAssociatedObject(self, &kLW) : nil;
    BOOL locked = NO;
    if (lw && ids.count) {
        atomic_fetch_add(&gLwCbs, 1);
        for (NSNumber *n in ids) { int r = lwLocked(n.unsignedIntValue); if (r < 0) break; if (r > 0) { locked = YES; break; } }
    }
    NSMutableArray<NSNumber *> *poSids = [NSMutableArray array];
    const BOOL po = !locked && pw && pwRendersPo(ids, poSids);
    if (!locked && !po) { ((void (*)(id, SEL))oCommit)(self, _cmd); return; }
    if (po && mfActive()) { mfCommit(self, _cmd, poSids); return; }   // 20261222a: no wait for this command buffer's completion
    if (locked) atomic_fetch_add(&gLwLocked, 1);
    // a completed handler must be added before commit; it runs after the plugin's surface writeback (nvmtl_ws_part_landed ->
    // nvmtlSurfaceOut*, then nvmtlFinishExecution). Bounded: a command buffer that waits for an event WindowServer signals
    // only after commit would otherwise stall the compositor.
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    [(id<MTLCommandBuffer>)self addCompletedHandler:^(id<MTLCommandBuffer> b) { dispatch_semaphore_signal(sem); }];
    ((void (*)(id, SEL))oCommit)(self, _cmd);
    const uint64_t t0 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    const long to = dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC));
    unsigned long us = (unsigned long)((clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - t0) / 1000);
    _Atomic unsigned long *cw = locked ? &gLwWaits : &gPwWaits, *ct = locked ? &gLwTimeouts : &gPwTimeouts, *cu = locked ? &gLwUs : &gPwUs, *cm = locked ? &gLwUsMax : &gPwUsMax;
    atomic_fetch_add(to ? ct : cw, 1);
    if (to && !locked && atomic_load(&gPwTimeouts) >= 3 && !gPwTripped) { gPwTripped = 1; NSLog(@"xemtl-powait-20261221f: 3 completions over 500 ms -- powait off in this process"); }
    atomic_fetch_add(cu, us);
    unsigned long m = atomic_load(cm); while (us > m && !atomic_compare_exchange_weak(cm, &m, us)) {}
    report();
}

// every 10 s per process: counters since the last report, to the log and to /private/tmp/xesnap-stats.<proc>.<pid> (rewritten each time)
static void report(void) {
    static _Atomic long last; static unsigned long pe, pr, pp, pb, pf, ps, pbs, ppa, pfu, pxp, pxf, pd, pss, psb;
    long now = (long)time(NULL), l = atomic_load(&last);
    if (now - l < 10 || !atomic_compare_exchange_strong(&last, &l, now)) return;
    unsigned long e = gEnc, r = gRefresh, p = gPassCopy, b = gBind, f = gFail, s = gSkip, bs = gBarSkip, pa = gPartial, fu = gFullRef, xp = gPxPart, xf = gPxFull, d = gDraws, ss = gSplitSample, sb = gSplitBar;
    if (l) {
        char line[2000];
        snprintf(line, sizeof line, "xemtl-barrier-snap-20261222a: %lds: encoders %lu draws %lu split-total %lu (sample/full %lu, barrier/partial %lu) barrier-skipped-nodraw %lu partial-copies %lu full-copies %lu passstart-copy %lu skipped-copy %lu bind %lu px-partial %lu px-full %lu fail %lu track %d selfenc %lu selfbar %lu mode %s | xemtl-lockwait-20261221f: %s cbs %lu checks %lu locked %lu waited %lu timeouts %lu wait-us %lu max-us %lu noaccel %lu | xemtl-powait-20261221f: %s cbs %lu po %lu waited %lu timeouts %lu wait-us %lu max-us %lu not-po %lu skip-q %lu | xemtl-markfirst-20261222a: %s released %lu calls %lu not-po %lu no-hold %lu no-seq %lu later %lu err %lu early %lu early-refused %lu gate-waits %lu gate-timeouts %lu gate-us %lu gate-max-us %lu",
            now - l, e - pe, d - pd, r - pr, ss - pss, sb - psb, bs - pbs, pa - ppa, fu - pfu, p - pp, s - ps, b - pb, xp - pxp, xf - pxf, f - pf, gTrack, (unsigned long)gSelfEnc, (unsigned long)gSelfBar, snapMode() ? "snapshot" : "barrier",
            !oCommit ? "not-installed" : gLwState < 0 ? "unavailable" : lwActive() ? "on" : "off", (unsigned long)gLwCbs, (unsigned long)gLwChecks,
            (unsigned long)gLwLocked, (unsigned long)gLwWaits, (unsigned long)gLwTimeouts, (unsigned long)gLwUs, (unsigned long)gLwUsMax, (unsigned long)gLwNoAccel,
            !oCommit ? "not-installed" : !pPoRoot || oPo < 0 ? "unavailable" : pwActive() ? "on" : "off", (unsigned long)gPwCbs,
            (unsigned long)gPwPo, (unsigned long)gPwWaits, (unsigned long)gPwTimeouts, (unsigned long)gPwUs, (unsigned long)gPwUsMax, (unsigned long)gPwNotPo, (unsigned long)gPwSkipQ,
            !gMfReady ? "not-installed" : mfActive() ? "on" : "off", (unsigned long)gMfRel, (unsigned long)gMfCalls, (unsigned long)gMfNotPo, (unsigned long)gMfNoHold,
            (unsigned long)gMfNoSeq, (unsigned long)gMfLater, (unsigned long)gMfErr, (unsigned long)gMfEarly, (unsigned long)gMfEarlyRef, (unsigned long)gMfGateW,
            (unsigned long)gMfGateTo, (unsigned long)gMfGateUs, (unsigned long)gMfGateMax);
        if (1) NSLog(@"%s", line);
        char path[160]; snprintf(path, sizeof path, "/private/tmp/xesnap-stats.%s.%d", getprogname() ?: "proc", (int)getpid());
        int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
        if (fd >= 0) { char out[2200]; int n = snprintf(out, sizeof out, "%ld %s\n", now, line); (void)write(fd, out, (size_t)n); close(fd); }
    }
    pe = e; pr = r; pp = p; pb = b; pf = f; ps = s; pbs = bs; ppa = pa; pfu = fu; pxp = xp; pxf = xf; pd = d; pss = ss; psb = sb;
}
static id w_rce(id self, SEL _cmd, MTLRenderPassDescriptor *d) {
    id e = ((id (*)(id, SEL, id))oRce)(self, _cmd, d);
    if (e && d) lwNoteTargets(self, d);
    if (!e || !d || !enabled()) return e;
    atomic_fetch_add(&gEnc, 1); report();
    if (!snapMode()) return e;   // barrier mode: no pass-start copy, no state until the pass samples its own target
    @try {
        id target = IVP(e, oTarget, UID); if (!target) return e;
        MTLRenderPassColorAttachmentDescriptor *c0 = d.colorAttachments[0];
        XSState *st = [XSState new];
        st->load = c0.loadAction == MTLLoadActionLoad;
        st->plain = c0.texture && !c0.resolveTexture && !c0.level && !c0.slice && !c0.depthPlane && !d.depthAttachment.texture
            && !d.stencilAttachment.texture && !d.visibilityResultBuffer && c0.texture.sampleCount <= 1;
        for (NSUInteger i = 1; st->plain && i < 8; i++) if ([d.colorAttachments objectAtIndexedSubscript:i].texture) st->plain = NO;
        if (!st->load && !st->plain) return e;                      // neither a pass-start copy nor a refresh can ever apply: keep no state
        if (st->load && !IVP(e, oBegun, uint8_t)) {
            id root = rootOf(target); XSRoot *r = snapFor(root, NO);    // a copy at pass start only for targets sampled in-pass lately
            if (r) {
                id snap = r->snap;
                if (atomic_load(&r->hot) <= 0) atomic_fetch_add(&gSkip, 1);
                else {
                    atomic_fetch_sub(&r->hot, 1);
                    if (!isViewOrOdd(root) && [(id<MTLTexture>)root width] == [(id<MTLTexture>)snap width] && !copyRootToSnap(e, root, snap)) {
                        st->snap = snap; atomic_fetch_add(&gPassCopy, 1); }
                }
            }
        }
        objc_setAssociatedObject(e, &kState, st, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } @catch (id x) { atomic_fetch_add(&gFail, 1); }
    return e;
}
static void w_sft(id self, SEL _cmd, id t, NSUInteger i) {
    if (t && enabled()) {
        XSState *st = objc_getAssociatedObject(self, &kState); id target;
        if (!snapMode()) {
            target = IVP(self, oTarget, UID);
            if (target && rootOf(t) == rootOf(target)) @try {
                if (!st) { st = [XSState new]; st->dirtyAny = IVP(self, oBegun, uint8_t) != 0; objc_setAssociatedObject(self, &kState, st, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
                if (!st->self) { st->self = YES; atomic_fetch_add(&gSelfEnc, 1); }
            } @catch (id x) { atomic_fetch_add(&gFail, 1); }
            ((void (*)(id, SEL, id, NSUInteger))oSft)(self, _cmd, t, i); return;
        }
        target = st ? IVP(self, oTarget, UID) : nil;
        if (target && rootOf(t) == rootOf(target)) @try {
            id root = rootOf(target); XSRoot *r = snapFor(root, YES);
            if (r) {
                if (!st->snap && refresh(self, st, root, r->snap, NO)) st->snap = r->snap;
                if (st->snap && !IVP(t, oParent, UID)) { t = st->snap; atomic_store(&r->hot, kHot); atomic_fetch_add(&gBind, 1); }
            }
        } @catch (id x) { atomic_fetch_add(&gFail, 1); }
    }
    ((void (*)(id, SEL, id, NSUInteger))oSft)(self, _cmd, t, i);
}
static BOOL barrierRefresh(id self) {
    if (!enabled()) return NO;
    if (!snapMode()) { XSState *s0 = objc_getAssociatedObject(self, &kState); if (s0) s0->dirtyAny = NO; return NO; }   // the driver's own in-pass barrier runs
    @try {
        XSState *st = objc_getAssociatedObject(self, &kState); id target = st && st->snap ? IVP(self, oTarget, UID) : nil;
        if (target && IVP(self, oBegun, uint8_t)) { id root = rootOf(target); return refresh(self, st, root, st->snap, YES); }
    } @catch (id x) { atomic_fetch_add(&gFail, 1); }
    return NO;
}
static void w_tb(id self, SEL _cmd) { if (!barrierRefresh(self)) ((void (*)(id, SEL))oTb)(self, _cmd); }
static void w_mb(id self, SEL _cmd, NSUInteger scope, NSUInteger a, NSUInteger b) {
    if (!((scope & 4) && barrierRefresh(self))) ((void (*)(id, SEL, NSUInteger, NSUInteger, NSUInteger))oMb)(self, _cmd, scope, a, b);   // MTLBarrierScopeRenderTargets = 4
}

static long ivarOff(Class c, const char *n) { Ivar v = c ? class_getInstanceVariable(c, n) : NULL; return v ? ivar_getOffset(v) : -1; }
static void tryInstall(void *ctx);
static void mfInstall(Class C, Class T);
static BOOL install(const char *path) {
    Class E = objc_getClass("XeMTLRenderCommandEncoder"), C = objc_getClass("XeMTLCommandBuffer"), T = objc_getClass("XeMTLTexture");
    if (!E || !C || !T) return NO;
    void *h = dlopen(path, RTLD_NOLOAD | RTLD_LAZY); if (!h) { gDisabledReason = 1; return YES; }
    pCopy = dlsym(h, "nvmtl_vk_cmd_copy_image"); pEnd = dlsym(h, "nvmtl_vk_cmd_end_render"); pBar = (barrier_fn)dlsym(h, "nvmtl_vk_cmd_barrier");
    if (!pCopy || !pEnd) { gDisabledReason = 2; return YES; }
    pPoRoot = (po_root_fn)dlsym(h, "nvmtl_po_root"); pPoCurrent = (po_current_fn)dlsym(h, "nvmtl_vk_po_current"); oPo = ivarOff(T, "_po");
    static const unsigned char want[] = { 0xc7, 0x83, 0x74, 0x06, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00 };
    if (memcmp((char *)pEnd + 0x12, want, sizeof want)) { gDisabledReason = 3; return YES; }   // end_render clears c->in_rp at 0x674
    oCb = ivarOff(E, "_cb"); oTarget = ivarOff(E, "_target"); oBegun = ivarOff(E, "_begun"); oPs = ivarOff(E, "_ps"); oPass = ivarOff(E, "_pass");
    oVisBuf = ivarOff(E, "_visBuf"); oVisActive = ivarOff(E, "_visActive"); oResolve = ivarOff(E, "_resolve"); oPassSamples = ivarOff(E, "_passSamples");
    oPassDepth = ivarOff(E, "_passDepth"); oHasSC = ivarOff(E, "_hasSC"); oSc = ivarOff(E, "_sc"); oParent = ivarOff(T, "_parent"); oViewParent = ivarOff(T, "_viewParent");
    oBaseLevel = ivarOff(T, "_baseLevel"); oBaseSlice = ivarOff(T, "_baseSlice");
    if (oCb != 8 || oTarget != 16 || oBegun != 40 || oPs != 1200 || oPass != 1296 || oVisBuf != 1256 || oVisActive != 1280 || oResolve != 48
        || oHasSC != 77 || oSc != 104 || oPassSamples != 56 || oPassDepth != 68 || oParent != 264 || oViewParent != 296 || oBaseLevel != 324 || oBaseSlice != 320
        || ivarOff(C, "_c") != kCmdbufC || class_getInstanceSize(E) != 2376) { gDisabledReason = 4; return YES; }
    Method m1 = class_getInstanceMethod(C, sel_registerName("renderCommandEncoderWithDescriptor:"));
    Method m2 = class_getInstanceMethod(E, sel_registerName("setFragmentTexture:atIndex:"));
    Method m3 = class_getInstanceMethod(E, sel_registerName("textureBarrier"));
    Method m4 = class_getInstanceMethod(E, sel_registerName("memoryBarrierWithScope:afterStages:beforeStages:"));
    if (!m1 || !m2 || !m3 || !m4 || !class_getInstanceMethod(T, sel_registerName("nvi"))) { gDisabledReason = 5; return YES; }
    oRce = method_setImplementation(m1, (IMP)w_rce); oSft = method_setImplementation(m2, (IMP)w_sft);
    oTb = method_setImplementation(m3, (IMP)w_tb); oMb = method_setImplementation(m4, (IMP)w_mb);
    { Method m5 = class_getInstanceMethod(C, sel_registerName("commit"));
      if (m5 && class_getInstanceMethod(C, sel_registerName("addCompletedHandler:"))) oCommit = method_setImplementation(m5, (IMP)w_commit); }
    // draw tracking: every void draw/dispatch/executeCommands method of the encoder class; if one cannot be wrapped (non-void, float arguments,
    // table full) tracking stays off and barriers behave as in 20261221 (split + full copy)
    { unsigned n = 0; Method *ml = class_copyMethodList(E, &n); int ok = 1; gNDraw = 0;
      for (unsigned i = 0; i < n; i++) {
          const char *nm = sel_getName(method_getName(ml[i]));
          if (strncmp(nm, "draw", 4) && strncmp(nm, "dispatch", 8) && strncmp(nm, "executeCommands", 15)) continue;
          char *rt = method_copyReturnType(ml[i]); int isv = rt && rt[0] == 'v'; free(rt);
          const char *te = method_getTypeEncoding(ml[i]);
          if (!isv || !te || strchr(te, 'f') || strchr(te, 'd') || gNDraw >= 96) { if (strcmp(nm, "dispatchQueue") && strcmp(nm, "dispatchType")) ok = 0; continue; }
          gDrawTab[gNDraw].sel = method_getName(ml[i]); gDrawTab[gNDraw].imp = method_getImplementation(ml[i]); gNDraw++;
      }
      if (ok && gNDraw >= 4) {
          for (unsigned i = 0, k = 0; i < n && k < (unsigned)gNDraw; i++) if (method_getName(ml[i]) == gDrawTab[k].sel) { method_setImplementation(ml[i], (IMP)drawTramp); k++; }
          gTrack = 1;
      }
      free(ml); }
    if (oCommit) mfInstall(C, T);
    gInstalled = 1; return YES;
}
static void tryInstall(void *ctx) {
    static int tries; static char path[1024];
    if (ctx) strlcpy(path, (const char *)ctx, sizeof path);
    if (gInstalled || gDisabledReason) return;
    if (install(path)) { if (gInstalled) NSLog(@"xemtl-barrier-snap-20261222a: active (draw tracking %d, %d draw methods, lockwait %s, powait %s, markfirst %s, _po ivar %ld)", gTrack, gNDraw, oCommit ? "hooked" : "NOT hooked", oCommit && pPoRoot && oPo >= 0 ? "hooked" : "NOT hooked", gMfReady ? "hooked" : "NOT hooked", oPo); else NSLog(@"xemtl-barrier-snap-20261222a: disabled (reason %d)", gDisabledReason); return; }
    if (++tries < 400) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 25 * NSEC_PER_MSEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ tryInstall(NULL); });
}
static void onImage(const struct mach_header *mh, intptr_t slide) {
    Dl_info di; if (!dladdr(mh, &di) || !di.dli_fname || gInstalled || gDisabledReason) return;
    if (strstr(di.dli_fname, "/XeMTLDriver.bundle/Contents/MacOS/XeMTLDriver")) tryInstall((void *)di.dli_fname);
}
__attribute__((constructor)) static void xesnap_init(void) { _dyld_register_func_for_add_image(onImage); }
// for the offline harness
int xesnap_status(unsigned long out[4]) { out[0] = gRefresh; out[1] = gPassCopy; out[2] = gBind; out[3] = gFail; return gInstalled ? 1 : -gDisabledReason; }
// for the offline harness: markfirst installed (1) or not (0); resolved offsets/symbols
int xesnap_markfirst_status(long out[8]) {
    out[0] = oHoldIds; out[1] = oHoldSeqs; out[2] = oParts; out[3] = oNextPart; out[4] = oPartSurf; out[5] = oSurf;
    out[6] = (long)gMarksKey; out[7] = (long)gWsLockP; return gMfReady;
}
