# wsstall-20261222: WindowServer main-thread stalls from xesnap 20261221f powait

Staged, NOT installed. Change: xesnap.dylib 20261221f -> 20261222a ("markfirst"). No kext change. XeGfxAccel stays 0.1.31,
and the Aux KC (XeGfx 0.0.55, XeGfxDisplay 0.7.13, XeGfxAccel 0.1.31, VoodooHDA 3.7.5d6) is not touched.

## Symptom (live, 20261221f, WindowServer stats file, 10 s windows)
`powait: on cbs 30615 po 364 waited 364 timeouts 0 wait-us 7353938 max-us 247103`: about 36 waits/s, about 20 ms each,
max 247 ms, all on WindowServer's main thread. Every command buffer that renders into a page-off surface (screen
capture, RustDesk) blocked in commit until it completed.

## Root cause (proven from XeMTLDriver 64186577 disassembly and the kernel source)
powait was a stopgap for a lock-order cycle:
- Locker (any thread that CPU-locks the surface; in WindowServer `-[XeMTLTexture nvmtlSurfaceIn]` holds the surface's
  @synchronized monitor first): IOSurfaceLock -> IOSurface::lockSurface (surface mutex) -> synchronize_device_caches ->
  nvXePoControl -> nvXePoPageoff -> `nvSurfWaitComplete(id)` waits up to x13_ms=1000 for the surface's marks.
- Worker (`-[XeMTLCommandBuffer nvmtlAdvancePart]` 0x73ed0 -> `nvmtl_ws_part_landed` 0x75550): it first runs
  `-[XeMTLTexture nvmtlTryPoCurrent]` (0x31120: objc_sync_enter(nvmtl_surface_sync(root)), then selector 5 which takes the
  surface lock) for every surface of the landed part. Only after that loop does it call `_nvmtl_ws_release` (0x762c8 ->
  0xbe2c0 -> selector 13 op 0 with the command buffer's seq).
- So the mark for GPU work that has already finished is released only after the worker gets a monitor or mutex the waiter
  holds. The waiter can only end by timing out at 1000 ms. That was the old freeze; powait avoided it by never letting a
  lock happen while marks are pending.

The violated contract: a mark must be released as soon as its GPU work has landed, without depending on any CPU lock.
The kernel cannot do this alone (rejected option (a)). It has no per-mark GPU fence: marks are created in
nvmtlSubmitWithEvents before the GPU submit (mark3 at 0x776c1, pump at 0x782dd), and xgFlipSnapshot only sees fences that
were already submitted. A completion check at lock time would therefore race with work that has not been submitted yet.

## Fix: xesnap 20261222a markfirst (`src/xesnap.m`, markfirst block; diff `xesnap-markfirst-vs-f.patch`)
1. Swizzle `nvmtlAdvancePart` (BOOL, `c16@0:8`) so it records the current command buffer in a thread-local. Swizzle
   `nvmtlTryPoCurrent` (BOOL, `c16@0:8`) so that, inside AdvancePart and for a page-off root surface, it first releases
   this command buffer's mark, then runs the original:
   - holds = objc_getAssociatedObject(cb, &_nvmtl_ws_marks_key). The local symbol is found through the image's nlist,
     by name.
   - Under `_nvmtl_ws_lock.lock` (the monitor `_nvmtl_ws_release` uses) it reads `holds.ids` contains sid and
     `holds.seqs[sid]`.
   - It skips the release when seq is 0, when a later part of the command buffer still writes the surface (the
     plugin's own rule), or when the surface is not page-off.
   - It then calls `IOConnectCallScalarMethod(XGDR client, 13, {sid, 0, 0, seq})`. This is the same call
     `_nvmtl_ws_release` makes next. The kernel release is per-seq and idempotent (`nvSurfMarkSeq(id,false,seq)`), so the
     plugin's later call is a no-op. The plugin's bookkeeping is not touched.
2. powait is replaced in commit:
   - Commit waits only if an earlier page-off command buffer into the same surface is still in flight (per-surface
     dispatch_group, ≤500 ms). This closes the one leftover cycle: a second command buffer's mark that the worker would
     reach only after the first command buffer's nvmtlSurfaceOut (which needs the surface lock).
   - After commit it marks the copy current again (20261221e earlymark, `nvmtl_vk_po_current`). A lock before
     completion therefore pages off the composited pixels (no black band) and waits only for GPU time, because the mark
     no longer depends on the locker.
3. Fallback: if any check fails at load, xesnap keeps 20261221f behaviour exactly. Checks: ivar offsets
   holds.ids 8, seqs 64, _parts 0x2388, _nextPart 0x2398, part.surfaces 0x2288, _surf 0xc8, _po 0x24c, _parent 0x108;
   both local symbols; both method encodings. The same fallback applies with a kill switch
   (`/Library/GPUBundles/xemtl/disable-markfirst` or `/private/tmp/xemtl-markfirst-off`), and after 3 gate timeouts.

Rejected (b) as stated (release from the completed handler): completed handlers run in nvmtlFinishExecution, after
part_landed and therefore after TryPoCurrent. They would still be blocked behind the same monitor.

## Proof
- Proven:
  - The cycle ordering, from disassembly: TryPoCurrent loop at 0x75e40-0x761b0, then the ws_release loop at 0x762c8.
  - The seq semantics and idempotence of op 0 (nvrm-accel.cpp:609-625).
  - Selector 13 accepts the same 'XGDR' client type xesnap already opens (the plugin opens g_mark_conn with 0x58474452).
  - The build is reproducible: two builds give the same sha.
  - Offline install check (`test/mftest.m`, device creation only, no GPU work, run with `DYLD_LIBRARY_PATH=<this dir>` so
    the plugin's weak link binds the staged dylib) printed:
    `markfirst INSTALLED: holds.ids 8 holds.seqs 64 _parts 0x2388 _nextPart 0x2398 part.surfaces 0x2288 _surf 0xc8 marks_key found ws_lock found`
    and `active (... lockwait hooked, powait hooked, markfirst hooked, _po ivar 588)`.
- Unproven (needs WindowServer, since page-off surfaces exist only there):
  - The stall drop in practice.
  - That every lock now waits only for GPU time.
  - The black-band behaviour of the restored earlymark. It is inherited from 20261221e, which fixed the band but froze
    because of the cycle that markfirst removes.
- Byte markers in xesnap.dylib: `xemtl-markfirst-20261222a`, `xemtl-barrier-snap-20261222a`, export
  `_xesnap_markfirst_status`.

## Install (one change per boot)
    bash xesnap-20261222a/install.sh status
    sudo bash xesnap-20261222a/install.sh xesnap     # gated: installed must be 20261221f 53721ea6, XeMTLDriver 64186577
    reboot
The backup goes to /var/db/hp-wsstall-20261222/. To roll back: `sudo bash xesnap-20261222a/install.sh rollback`, then
reboot. To fall back without reinstalling: `sudo touch /Library/GPUBundles/xemtl/disable-markfirst` (takes effect within 1 s).

## Test plan (after reboot)
1. `log show --last 5m --predicate 'eventMessage CONTAINS "xemtl-"' | grep -E "active|markfirst"`: expect
   `markfirst hooked`, and no `not installed` line.
2. Run a screen capture or RustDesk session for 1-2 minutes, then `bash xesnap-20261222a/install.sh status`. Expect:
   - markfirst `on`, `released` > 0, `err 0`;
   - `gate-waits` small, with `gate-max-us` well under 16000;
   - powait `waited` = 0 (powait no longer waits while markfirst is on);
   - `early` > 0.
   - Success metric: powait waits → 0, and gate wait-us ≪ 1 frame.
3. `grep -c "ws late" /tmp/xemtl.log` before and after the session should not grow. A late release now means something
   other than the cycle.
4. Take screenshots (Cmd-Shift-3 and an app capture) during the session: no black band.
5. If WindowServer hitches or the band returns, touch the kill switch, capture the stats line, and roll back.

## Second lead (coordinator): nvrm-accel.cpp:3214 `md->complete()` right after xgFlipMap
Refuted as the cause of the panics, so no kext hunk was staged:
- /Volumes/OCBOOT has 7 panic files, not 12-20.
- The 3 from 2026-12-20 (101408/101602/101729) are identical: WindowServer IOAccelSurface externalMethod ->
  IOAccelLegacySurface::set_shape_backing_length_ext -> update_shape -> NMXResource::free + 0xf1 ->
  IOAccelResource2::unlock_vidmem(task) + 0x3a, with RDI/CR2 = 0x100000000. That is a CPU dereference of a bogus pointer
  in resource free, on XeGfxAccel **0.1.27** (the installed version is 0.1.31).
- The 4 from 2026-12-19 are XeGfx 0.0.47 `ct_write` (GuC CT, write fault) during i915_driver_probe at boot.
- Neither involves the flip path. A GGTT page scanned by the display engine cannot raise a CPU page fault.

Latent but unproven: after `complete()`, the front and previous frames are kept alive only by an IOSurface retain
(gXeFlipFront/Prev). Their pages are not wired while the plane scans them (`gXeFlipFrontMd/PrevMd` are declared at :2456
but never used; the X3 path at :7004 has the same pattern). If the VM moved or compressed such a page, the result would be
wrong pixels or a DMA fault, not these panics. A proper fix would keep each descriptor prepared until its slot is proven
unscanned (front/prev/uncertain hand-off plus the reset at :4256). That belongs in a separate, testable kext change, not
in this one.
