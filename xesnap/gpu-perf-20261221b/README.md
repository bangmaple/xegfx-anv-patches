# gpu-perf-20261221b (STAGED, NOT INSTALLED): xesnap dirty-rect build

Replaces xesnap.dylib 7e9219bf (installed). XeMTLDriver 64186577 is not touched. Rollback restores 7e9219bf.
Install: `sudo bash install.sh install` then reboot. Rollback: `sudo bash rollback.sh`. Status: `bash install.sh status`.
Kill switch unchanged: `touch /private/tmp/xemtl-barrier-snap-off`.

## Why the previous builds cost 35-40 points of GPU busy (evidence, 10 s windows, installed 7e9219bf, idle desktop)
WindowServer: encoders 10.2-12.7k (1000+/s), refresh(pass split+copy) 1055-1413 (about 130/s), passstart-copy 1731-2332 (about 200/s),
bind 910-1269, skipped-copy 8-43. Every refresh and pass-start copy is a FULL-TARGET copy (nvmtl_vk_cmd_copy_image, with its own barriers
and layout transitions) and every refresh also ends the physical pass and begins a new one. About 330 full-target copies/s plus about 130
pass splits/s, for a compositor that only changes small damage rectangles. Not the loadAction/storeAction: xesnap only ORs LOAD into the
resumed half of a split pass (what 02ca433 does) and never touches storeAction/MSAA/memoryless; the cost is copy bandwidth + pass splits.
Terminal: refresh 45-51/s with only about 25 encoders/s, i.e. several texture barriers per encoder.
The counters ARE in the log, but only with `--info --debug` (they are Df level): `log show --last 2m --info --debug --style compact --predicate 'eventMessage contains "xemtl-barrier-snap"'`.

## Change
1. Draw tracking: every void draw*/dispatch*/executeCommands* method of XeMTLRenderCommandEncoder (17 on the installed driver) gets a
   register-preserving trampoline (offline-tested with a 9-argument method, stack args intact). Each draw records the bounding box of what it can
   write: its scissor (encoder ivars _hasSC 77 / _sc 104, checked at load), or the full target if unscissored, and dispatch/executeCommands = full.
2. A texture/memory barrier with the snapshot already current for this encoder (pass-start copy or earlier refresh) and NO draw since: skipped
   entirely (no pass split, no copy). Pre-draw barriers and double barriers cost nothing now.
3. Otherwise the barrier copies only the dirty rectangle (nvmtl_vk_cmd_copy_image takes sx,sy,dx,dy,w,h; verified against the installed disassembly 0xb1790)
   into the snapshot. Sound because the snapshot equals the target at the last refresh and only draws of this pass changed it since.
   The first self-sample (no snapshot yet) and the pass-start copy still copy the whole target (target may have changed outside this encoder).
4. Fail-safe: if any draw-like method cannot be wrapped (non-void, float args, table full) tracking stays off (`track 0`) and behaviour equals 7e9219bf.
5. Counters: log line every 10 s (when active) and a file `/private/tmp/xesnap-stats.<proc>.<pid>` rewritten every 10 s:
   encoders, draws, split-total (sample/full vs barrier/partial), barrier-skipped-nodraw, partial-copies, full-copies, passstart-copy, px-partial, px-full, fail, track.

## Cost model (per second)  C_full = target bytes x2 (read+write) + copy barriers; S = pass end+begin
before: 200 C_full (pass start) + 130 (S + C_full) = 330 C_full + 130 S
after : 200 C_full + (130 - skipped) S + (130 - skipped) C_rect;  C_rect = C_full x (dirty area / target area), dirty area = scissor union.
Expected: barrier copies shrink to the damage-rect fraction and barrier-with-no-draw cases vanish; pass-start copies (about 60% of the remaining
bandwidth) are NOT reduced: whether the pass will self-sample is unknown at pass start, and skipping them risks the stale tile for non-plain passes.
So this build lowers GPU busy but I cannot promise 17%: unmeasured (no load tests allowed). The new counters give px-full/px-partial per 10 s
to compute copy bandwidth and the skip ratio; compare `util` with the kill switch as before.

## Root-cause path (not taken, and why)
The underlying defect is that on Intel the render cache is not coherent with the sampler for a texture that is also the pass attachment
(WTL 3d35d48 added an in-pass barrier for the cursor square; 6290196/02ca433 moved to snapshots after Chrome-style stale tiles). A real fix is
passes with GENERAL-layout attachments + a declared self-dependency + a by-region COLOR_ATTACHMENT_WRITE -> SHADER_READ barrier before each
self-sampling draw. The installed driver has the infrastructure (XEMTL_FBFETCH_WS opt-in, attachments also input attachments, self-dependency passes) but
lacks nvmtl_self_tex_barrier, and enabling it for WindowServer changes every WS render pass, which cannot be validated without GPU tests; upstream itself still ships the copy.
Not attempted blind. It is the follow-up if this build is not enough: XEMTL_FBFETCH_WS=1 on WindowServer + the barrier from the dylib, with xesnap off, A/B on a test boot.

## Risk
Medium. Same hook points as 7e9219bf plus 17 trampolined draw methods on WindowServer's hot path (about 1000 draws/s extra associated-object lookup, negligible).
Failure: stale tile if some write path bypasses the wrapped draws (blit/compute writes inside the pass are impossible; encoder is a render encoder). Fallback: rollback.
Offline: builds; load harness reports active, `draw tracking 1, 17 draw methods`, status rc=1. Not proven: behaviour under real draws.
