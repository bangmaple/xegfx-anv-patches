# xesnap 20261221d "lockwait" + XeGfxAccel 0.1.31: fix for banded full-display screenshots

Nothing here is installed. For the root cause see ../README.md.

## Root cause, in short
WindowServer locks a screenshot IOSurface read-only *before* it draws into it, and reads it under that lock. XeMTL page-off
draws into a private Tile4 copy. The accelerator refuses the "current" mark because the surface is locked. The plugin
then copies private -> pages on the completion thread ("copied out now"). WindowServer's commit returns at *scheduled*
(XeMTLDriver kernel-wait mode). WindowServer reads before that copy is done, so the top rows are zeros.
Live A/B: with page-off on, 6 of 8 captures were banded. With page-off off, 16 of 16 were clean.

## Fix
- **Part A, XeGfxAccel 0.1.31** (`accel-sel14.patch`, against accel 0.1.30 = src/gpu-core19c/accel-final/tree):
  - New XGDR user-client selector 14: surface id -> (read-only locks, write locks) held now. These are the
    IOSurface +0x228 and +0x22c counts that nvXePoCurrent already reads.
  - Read-only, and any process may call it.
  - Needed because selector 3's lock seeds move only on write locks, and the screenshot lock is read-only
    (measured with test/seeds).
- **Part B, xesnap 20261221d** (`xesnap-lockwait.patch`, against 20261221c e71436ed):
  - Active in WindowServer only.
  - `-[XeMTLCommandBuffer renderCommandEncoderWithDescriptor:]` (already hooked) records the IOSurface IDs of the
    color attachments.
  - The new `-[XeMTLCommandBuffer commit]` hook asks selector 14 for those surfaces. If one is CPU-locked, it adds a
    completed handler before commit and waits for it after commit, for at most 500 ms.
  - The plugin runs the surface copy-out (nvmtl_ws_part_landed -> nvmtlSurfaceOut) before nvmtlFinishExecution, so
    the wait covers the writeback.
  - Ordinary composites are unaffected: their targets are not locked, and the check is one ioctl per target surface.
  - If selector 14 is missing (accel 0.1.30), the lockwait turns itself off for the process ("-- off" in the log) and
    xesnap behaves exactly as c.
  - Stats are appended to /private/tmp/xesnap-stats.WindowServer.<pid> after "| xemtl-lockwait-20261221d:".

## Builds (both reproducible: rebuilt twice, byte-identical; base trees rebuild to the installed hashes)
- `xesnap.dylib`
  - build: `bash build.sh` (adds -framework IOKit -framework IOSurface).
  - `otool -L`: Foundation, Metal, IOKit, IOSurface, libobjc, libSystem, CoreFoundation.
  - install name is still /Library/GPUBundles/xemtl/xesnap.dylib.
  - strings: `xemtl-barrier-snap-20261221d`, `xemtl-lockwait-20261221d: WindowServer commit into a CPU-locked IOSurface
    waits until completed`; there is no 20261221c string left.
- `accel/XeGfxAccel.kext`
  - build: `SDKROOT=.../MacOSX15.4.sdk OUTROOT=... bash build/nvgfx/build_nvaccel.sh xegfxaccel`, then `codesign -f -s -`.
  - version 0.1.31; marker string `xegfxaccel-0.1.31 sel14-lockcounts screencap-garble-20261221`.

## Tested (test process only, never WindowServer; one 1024x600 clear pass x5, no load)
`test/lwtest.m`: locks an IOSurface read-only, renders into it with Metal, and reads it under the lock right after
commit.

| xesnap | Lockwait override | Status after commit | Pixel mismatches |
|---|---|---|---|
| c (installed) | none | 3, scheduled | 5 of 5 (stale pixels) |
| d | `XESNAP_LOCKWAIT_ANYPROC=1 XESNAP_LOCKWAIT_TEST_LOCKED=1` | 4, completed | 0 of 5 |
| d | without ANYPROC (not WindowServer) | 3 | 5 of 5 (inactive, as designed) |
| d | ANYPROC, on running accel 0.1.30 | — | logs "selector 14 answered 0xe00002c2 -- off" and degrades cleanly |

`XESNAP_LOCKWAIT_TEST_LOCKED` stands in for selector 14 because 0.1.30 is loaded. It is ignored in WindowServer.

**Not tested:**
- selector 14 itself (it needs 0.1.31 loaded: run `test/lockcounts` after the reboot);
- the real WindowServer screenshot path;
- the ordering in the binary XeMTLDriver (it was inferred from the NvGfx plugin source).

## Install (one change per boot)
1. `sudo bash install.sh accel`: checks for 60a44b04 and backs up to /var/db/hp-screencap-garble-20261221. It then
   rebuilds the Aux KC, checks it with kmutil inspect, and restores 0.1.30 if that fails. Reboot.
   Verify: `bash install.sh status` should show 0.1.31 loaded. `test/lockcounts` should show ro/rw counts that move
   with the locks.
2. `sudo bash install.sh xesnap`: checks for e71436ed and XeMTLDriver 64186577, backs up the old xesnap, and moves the
   new file into place (new inode). Reboot, because xesnap only loads when WindowServer starts.

## Verify
```
for i in $(seq 8); do screencapture -x /tmp/v$i.png; sleep .5; done; python3 -I ../rowstat.py /tmp/v*.png   # all band_rows=0
bash install.sh status      # lockwait: on, locked/waited rise ~1 per capture, timeouts 0, noaccel 0
```
Also watch UI smoothness. Each screenshot now waits for its composite, which takes a few ms.

## Kill switch and rollback
- Live, no reboot: `touch /private/tmp/xemtl-lockwait-off` (re-read once a second). Persistent:
  `sudo touch /Library/GPUBundles/xemtl/disable-lockwait`.
- `sudo bash rollback.sh xesnap` restores e71436ed. `sudo bash rollback.sh accel` restores 0.1.30 and rebuilds the
  Aux KC. Reboot after either one.

## Risks
- The accel reads the IOSurface +0x228/+0x22c offsets for macOS 25G241. These are the same offsets 0.1.30 already
  relies on in nvXePoCurrent. Values >= 4096 are treated as "unknown layout" and answered NotFound.
- If the XeMTLDriver binary runs the copy-out after its completed handlers, the wait is too short and the bands remain
  (lower risk). Check the band count after install.
- The 500 ms cap per screenshot composite bounds any hang. Timeouts are counted.
