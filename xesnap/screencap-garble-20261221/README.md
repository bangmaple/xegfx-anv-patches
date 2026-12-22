# Full-display screenshot garble (2026-12-21)

Nothing here is installed. No binary was built: see "Why no build".

## Symptom, as measured now
- `screencapture -x` (3840x2400) and Cmd+Shift+3: about 60-75% of captures have a band at the top, of random height
  (94-480 rows), of pure 00000000 pixels (alpha 0, never written). Below it the desktop is correct. The edge is
  ragged over 2-9 rows. Nothing else is wrong in the image. The same happens with -R and -D1. `-l <window>` is always fine.
- The band height is random and not 32-row aligned, so it is not a tiling or stride error. It is a buffer read while
  it is still being written: the reader starts at the top and reads zeros until it passes the copy that is filling
  the pages.
- The user's Cmd+Shift+3 (black top band, "content shifted up") shows the same thing: the band covers the menu bar and
  the window title.

## Root cause (proven by a live A/B and the source; the fix itself is not built)
Capture path: WindowServer renders the display into a new 3840x2400 BGRA IOSurface. It locks that surface *before* it
draws it and reads it under that lock (accel nvrm-accel.cpp nvXePoCurrent, §37.3 comment).
1. XeMTL "page-off" (§36.12, reference patch 0026 nvmtl_po_want) gives every full-size, non-scanout BGRA render target
   that WindowServer draws into a private (Tile4) GPU copy instead of an image over its pages.
2. When the GPU finishes, nvmtlSurfaceOutDirtied: asks the accelerator to make the copy current. The accelerator
   refuses because the surface is locked (`refused while locked`, +2 per capture). The plugin then logs "copied out
   now" and copies private -> pages on the completion thread.
3. In WindowServer the plugin runs in kernel-wait mode (nvmtl_ws_kernel_waits, at NVMTLObjects.m:5090). Commit returns
   at *scheduled*, not completed, because only the display flip waits for the surface marks. Nothing makes the lock
   holder wait for that later copy-out. WindowServer reads the pages while the copy is still running, so the rows it
   reads before the copy reaches them are zeros.
So the broken contract is: "a surface read under a CPU lock taken before the draw is complete when WindowServer's
commit returns". Page-off assumes a later CPU lock will page the surface off and wait. A screenshot surface never gets
that later lock.

A/B (live, no restart; the knob is read about once a second; `/private/tmp/xemtl-no-pageoff`):
- page-off on: 6 of 8 banded (refused-while-locked 150 -> 166)
- page-off off: 16 of 16 clean (two runs; the counter did not move)
- on again (control): bands came back
(`evidence/ab-bands.txt`, `evidence/on1.png` banded, `evidence/nq1.png` clean.)

xesnap is not involved. In WindowServer it made 0 snapshot copies (`/private/tmp/xesnap-stats.WindowServer.207`: split
0, copies 0). With `/private/tmp/xemtl-barrier-snap-off` the bands remained (2 of 8). The off switch is honoured live:
it is checked about once a second per encoder, and its stats file stops updating.

## What is NOT proven
- The original `screencapture-full.png` (full-frame horizontal noise) did not reproduce in about 60 later captures. It
  is probably the same unsynchronised read catching Tile4 bytes, or a failed copy-out (the copy-out-failed path keeps
  the private copy). This was not demonstrated.
- That the design patch fixes it. It cannot be built here. Also not verified: whether waitUntilCompleted in the real
  XeMTL source returns after surface-out.
- Without page-off, captures were clean in 16 of 16. WindowServer still only waits for "scheduled", so in theory a
  direct-to-pages draw can race too. It was not seen, because there is no extra copy after completion.

## Fix
`screencap-locked-surface.patch` (design):
- A, accel: the selector 13 commit-mark reply gets bit 8, "surface CPU-locked now".
- B, XeMTL: a WindowServer command buffer that writes such a surface does waitUntilCompleted instead of
  waitUntilScheduled. This affects screenshot surfaces only, not every composite.
Both parts are needed. Part B must be built from the XeMTL source that produced the installed XeMTLDriver.

### Why no build
There is no XeMTL plugin source tree on this machine that matches the installed XeMTLDriver (sha256 6418657739348650...,
strings "re-laid out in place" and "nvmtl_po_register" are not in ~/hackintosh/src). Only reference patches exist.
Building accel part A alone would change nothing, so it was not built.

## Mitigation available now (a knob, not the fix)
- Live, until reboot: `touch /private/tmp/xemtl-no-pageoff` (remove the file to undo). Effect was immediate in the A/B (captures 3 s after touching were clean).
- Persistent (needs sudo; the user decides): `sudo touch /Library/GPUBundles/.xemtl-no-pageoff`. Rollback:
  `sudo rm /Library/GPUBundles/.xemtl-no-pageoff`.
- Cost: offscreen WindowServer render targets lose their private Tile4 copy, so composites may be slower. This was not
  measured, because load tests are not allowed. Watch for UI smoothness.

## Verify (after the knob or the fix)
`for i in $(seq 8); do screencapture -x /tmp/v$i.png; sleep .5; done; python3 -I rowstat.py /tmp/v*.png`.
Every line should show `band_rows=0`. With the fix (not the knob), `sysctl -n debug.nvaccel_iop_xe_po | head -1` still
shows "refused while locked" rising by 2 per capture, and the images are clean.

## Files
- `screencap-locked-surface.patch`: design patch, accel part A and plugin part B.
- `rowstat.py`: top-band height per image (sips -> BMP, stdlib only). `edge.py`: band-edge raggedness.
- `evidence/`: A/B band table, banded and clean samples, page-off counters.
