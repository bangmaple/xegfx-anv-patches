# xesnap 20261221e "earlymark": fix for banded full-display screenshots (replaces 20261221d)

Nothing here is installed. Background: ../README.md (page-off root cause) and ../xesnap-d/README.md (lockwait, accel 0.1.31).

## Why d did not work (measured live, accel 0.1.31 + xesnap d loaded)
- 8 captures were banded at 0,0,969,534,980,0,551,1107 rows.
- Lockwait counters: "locked 1 waited 1" before the captures and still "locked 1 waited 1" after. None of the 8 screenshot
  command buffers saw a locked target at commit.
- In the same captures the accelerator counted "refused while locked" +2 per capture (debug.nvaccel_iop_xe_po). This is
  nvXePoCurrent, called at GPU completion, finding the surface locked.
- So the lock is taken after commit returns and before completion. Commit returns at scheduled
  (`/private/tmp/xemtl-ws-nowait`, kernel-wait mode).
- In one capture (band 1134 rows) the lock watch showed the capture surface: id 40, 3840x2400, with 2 commit marks.
  It is reused or new per capture.
- The design assumption in the accel and the plugin ("WindowServer locks a screenshot surface before it draws it",
  nvrm-accel.cpp nvXePoCurrent §37.3) is wrong on this macOS.
- The same race reproduces in a test process: lwtest with d/e injected, no lock at commit, read right after commit gives
  stale pixels 5 of 5 times.

## Root cause (contract)
- A page-off surface (the plugin's private Tile4 copy) gets the accelerator's IOSurfaceDeviceCache made current only at
  completion (nvmtlSurfaceOutDirtied: -> nvmtl_vk_po_current -> selector 5).
- A CPU lock between commit and completion therefore finds no current cache. IOSurface::lockSurface pages nothing off and
  returns the stale pages at once: zeros for a fresh screenshot surface.
- At completion the accelerator refuses the mark because the surface is locked. The plugin then copies the private copy
  out ("copied out now") while WindowServer is already reading, so the rows not yet copied stay black.
- The contract that is violated: a CPU lock of a surface with committed, unfinished GPU writes must see those writes.

## Fix (xesnap only; accel unchanged: 0.1.31 stays, and 0.1.30 also works for this part)
`xesnap-earlymark.patch` (against d):
- Right after the original `-[XeMTLCommandBuffer commit]` in WindowServer, xesnap looks at each IOSurface the command
  buffer renders into.
- If the plugin holds that surface as a private copy (exported `nvmtl_po_root(sid)` is non-nil and its `_po` ivar is
  set; the ivar offset is resolved at load, 588), xesnap calls the plugin's own `nvmtl_vk_po_current(sid)`. That is
  selector 5 on the plugin's own connection, so the cache is current from commit on.
- A CPU lock from then on runs nvXePoControl op 0 -> nvXePoPageoff:
  - waits for the committed composites (nvSurfWaitComplete);
  - has the plugin's page-off thread copy the private image to the pages (host_xfer, ordered after the committed work
    on the device queue);
  - returns with the pages current (300 ms cap).
  This is the same path every long-lived page-off surface already takes ("page-offs 26, timed out 1" this boot).
- At completion the accelerator refuses the mark if the lock is still held. The plugin's copy-out then writes the same
  bytes again (harmless). If the lock was already released, the mark is taken as before.
- Lockwait from d is kept for locks taken before commit.
- The mark happens after the original commit, so the composite's pending marks already exist when a lock arrives.
  WindowServer's capture lock follows on the same thread after commit returns.

## Build (reproducible: two builds are byte-identical)
- `bash build.sh` -> sha256 559552e2c48cb0d0... (see SHA256SUMS).
- `otool -L`: Foundation, Metal, IOKit, IOSurface, libobjc, libSystem, CoreFoundation.
- install name: /Library/GPUBundles/xemtl/xesnap.dylib.
- strings: `xemtl-barrier-snap-20261221e`, `xemtl-lockwait-20261221e`, `xemtl-earlymark-20261221e: WindowServer commit
  into a page-off surface ...`; no 20261221d strings.

## Tested / not tested
- Tested in a test process only (`test/lwtest.m`, DYLD_INSERT_LIBRARIES):
  - the hooks install ("lockwait hooked, earlymark hooked, _po ivar 588");
  - the lockwait path is unchanged (forced lock: status 4, 0 of 5 mismatches);
  - without a lock at commit: stale 5 of 5. This is the live race in miniature, and the reason d missed.
- NOT tested:
  - the earlymark itself. Selectors 5-8 are WindowServer-only and the plugin makes private copies only there, so only a
    WindowServer boot can test it;
  - that the screenshot lock really arrives on the commit thread after commit returns. If another thread locks before
    the mark, that capture can still band; check "refused" against the band count.

## Install (one change; accel 0.1.31 is already installed)
`sudo bash install.sh xesnap`:
- checks that the installed xesnap is d 48b02490 or c e71436ed, and XeMTLDriver 64186577;
- backs up to /var/db/hp-screencap-garble-20261221/xesnap.dylib.before-e;
- installs as a new inode.
Then reboot.

## Verify
```
bash install.sh status   # earlymark: on, marks/taken grow, refused ~0; lockwait line as before
for i in $(seq 8); do screencapture -x /tmp/v$i.png; sleep 1; done; python3 -I ../rowstat.py /tmp/v*.png   # all band_rows=0
sysctl -n debug.nvaccel_iop_xe_po | head -1   # "page-offs" should grow ~1-2 per capture (the lock now pages off)
/usr/bin/log show --last 5m --predicate 'process == "WindowServer"' | grep earlymark   # first 16 marks: "taken"
```
Also watch UI smoothness. A CPU lock between commit and completion now waits for the GPU and a copy, a few ms.
Surfaces paged off more than 4 times a second are demoted by the plugin.

## Kill switch and rollback
- Live, no reboot: `touch /private/tmp/xemtl-earlymark-off` (re-read once a second; xesnap then behaves as d).
- Persistent: `sudo touch /Library/GPUBundles/xemtl/disable-earlymark`.
- `sudo bash rollback.sh` restores the xesnap that was replaced (d or c). Reboot.
- The accel rollback is still ../xesnap-d/rollback.sh accel.

## Risks
- One extra selector-5 ioctl per WindowServer commit into a page-off surface. It is cheap (a lookup and setCurrent);
  the counters show how many.
- More CPU locks now page off instead of reading stale pages. They are correct but slower. A lock waits at most
  300 ms; timeouts appear as "timed out" in debug.nvaccel_iop_xe_po.
- It depends on the XeMTLDriver 64186577 exports `nvmtl_po_root` and `nvmtl_vk_po_current` and on the `_po` ivar.
  If any is missing, earlymark reports "unavailable" and xesnap behaves as d.
