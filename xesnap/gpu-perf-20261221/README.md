# gpu-perf-20261221  (STAGED, NOTHING INSTALLED)

Question: did GPU frequency/power/performance regress after core19 (DMC loaded, 23:11 boot) / core19c + accel 0.1.30 + xesnap (00:08 boot)?

## Evidence (passive only; no load run by this agent)
| what | before | now |
|---|---|---|
| GT policy (CoreMonitor helper log, /Library/Logs/CoreMonitor/helper.log) | AC custom: `gpu_min 800->2250`, same line every boot 12-20 17:57 .. 23:11 | identical at 00:08 (min=max=2250) |
| GT act MHz on AC (debug.xegfx_gt) | 12-16 (min 1800): 1600,300,1700,1800,900 and YouTube 1550/400/1250; 12-19 (core18c, min 2250): 1600 | 60 s quiet desktop 00:18: mean 1559, 11 samples <=550 (RC6/idle), 5 at 2250; 60 s earlier: mean 1677 |
| req vs act | req 2250 > act, "not SLPC" (HP-NOTES 12-15: firmware EDP/PL4 limit, AC GPU ~1850) | same; hphwp PL4(601)=127 W, GT0_PERF_LIMIT_REASONS log bit = PL4/EDP only (status bit set during bursts, e.g. 0x01000100) |
| DMC | none loaded | v2.23 loaded; debug.xegfx_dc: DC_STATE_EN none, DC3->DC5 count 0, DC_off well held; display DC states never entered while the panel is lit |
| accel 0.1.30 xgPsrFlush | n/a | debug.nvaccel_psr_flush 0 calls, fail 0 (inert); psr_info: no PSR-capable encoder |
| GT/SLPC code core18c -> core19c | | `diff -r` of the two trees: no change in intel_gt/rps/slpc, xg_i915_gt_*, xegfx_gt_min or xg_pm gating; changes are DMC firmware load (+ xg_fw_no_dmc switch), PSR hook/sysctls, GSC message, debug.xegfx_dc/psr_info. The core18c gate only affects sysctl reads in D3 |
| Device Utilization (ioreg IOAccelerator) | no stored baseline | 28 % mean on a mostly idle desktop, WindowServer 8 % CPU (quiet run); 35 % mean during run 1 |

Contaminants during sampling: another agent ran `carender` (usb/xemtl-roundclip-20261221/tools, ~100 % CPU + GPU) 00:15-00:17, and Spotlight was re-indexing after the boot (mds_stores 330 %, mdworker_shared 60 % x ~8 for ~8 min). Both push package power into the PL4/EDP clamp and raise WindowServer latency. carender is a live GPU load against the "no live load tests" rule.

## Conclusion
- NO frequency regression is visible: policy, min/max, act distribution, req/act gap and limit reasons match 12-16 and 12-19. GT/SLPC code did not change in core19/19c; DMC does not touch GT clocks (only display DC states, which never engage here).
- The GPU is power-limited (act < req) by the firmware EDP/PL4 clamp, as before. Anything that adds GPU or CPU work lowers act further.
- Added work that did arrive on the 00:08 boot: xesnap.dylib 3525ccde. For every render encoder in every GPU process it allocates state + an associated object; for any target ever self-sampled it does a FULL-target copy at EVERY later pass start (sticky, even for passes that never sample), and each in-pass sample/barrier ends the pass, copies, and resumes with LOAD. 1920x1200 BGRA = 9.2 MB per copy. It has no externally readable counters, so the per-frame count could not be measured (UNPROVEN whether it explains the feeling of slowness).
- Spotlight reindex right after the boot is the other plausible cause and is transient.

## Fix (staged, root cause of the proven extra work, unproven benefit)
`xesnap.dylib` 20261221 (src/xesnap.m diff vs 3525ccde):
1. Pass-start copy only while the target was sampled in the last 4 passes (`XSRoot.hot`, set to 4 at every bind, decremented per pass start). A target that stops being self-sampled stops costing a copy per pass. A pass that samples without a recent sample still works: first sample takes the existing refresh path (pass split + copy), same as the first-ever sample before.
2. No per-encoder state for passes that are neither LOAD nor plain (nothing can apply to them).
3. Counters in the log: once per 10 s per process that self-sampled or skipped, `xemtl-barrier-snap-20261221: 10s: encoders N refresh(pass split+copy) N passstart-copy N skipped-copy N bind N fail N`. This gives the per-frame count (divide by the frame rate) so a region-limited copy can be designed from data.
XeMTLDriver (64186577) is unchanged; only the dylib is swapped (new inode + rename, never in place).
Not changed: steady per-frame cost for a target sampled every frame (WindowServer) is the same as before; if the counters show 2+ refreshes per frame there, the next step is a dirty-rect copy or dropping the in-pass split, which needs the numbers first.

## Install (user; one change, then log out/in)
    cd ~/hackintosh/usb/gpu-perf-20261221 && shasum -a 256 -c SHA256SUMS
    bash install.sh status                 # expects xesnap 3525ccde, XeMTLDriver 64186577
    sudo bash install.sh install           # refuses on any other sha
    log out and back in (or reboot)
Rollback: `sudo bash rollback.sh` (restores 3525ccde from /var/db/hp-gpu-perf-20261221 or orig/), log out/in. Instant off without reinstall: `touch /private/tmp/xemtl-barrier-snap-off` (checked every second, no relogin).

## Verify
- `bash gt-sample.sh 60 > before.txt` / `after.txt` on the same idle desktop, AC, after Spotlight settles (`ps -Ao pcpu,comm | sort -rn | head -3`): compare act_mean, util_mean, ws_cpu_mean. Passive, no load.
- `/usr/bin/log show --last 2m --style compact --predicate 'eventMessage contains "xemtl-barrier-snap-20261221:"'`: WindowServer counters; `fail` must stay 0.
- A/B for the slowness question without installing: `touch /private/tmp/xemtl-barrier-snap-off`, wait 20 s, `bash gt-sample.sh 60`, `rm` the file, repeat. If util/act do not move, xesnap is not the cause.

## Risk
Medium-low: same WindowServer-critical hook points as 3525ccde, smaller change set (counter, hysteresis, early return). Built and codesigned offline (`bash build.sh`), exports/load commands match the original; NOT run against the GPU (rules). Failure modes as 3525ccde: garbled/black screen, WindowServer crash loop -> rollback from OCSAFE/HP profile. Behaviour difference: a target sampled again after >4 non-sampling passes gets its first snapshot content at sample time instead of pass start (Metal leaves unsynchronised self-reads undefined; this equals the first-ever sample today).
