# gpu-perf-20261221c: in-pass barrier instead of snapshot copies (root-cause path)
Staged only. Nothing installed. XeMTLDriver (64186577) is NOT modified; only xesnap.dylib is replaced.
## Mechanism
Defect: Intel render-target cache is not coherent with the sampler/texture cache for a texture that is both the pass attachment and sampled.
Fix (what Mesa ANV does): before each draw that follows a draw which wrote a self-sampled target, emit an in-pass vkCmdPipelineBarrier
(nvmtl_vk_cmd_barrier: MEMORY_WRITE -> MEMORY_READ|WRITE, ALL_COMMANDS) = RT-cache flush + texture-cache invalidate + stall. Microseconds, no copy, no pass split.
- Self-sampling is detected at setFragmentTexture (root of the texture == encoder target); the texture is passed through unchanged (no snapshot).
- Draw wrappers (17 methods) mark the target dirty; the barrier is emitted lazily only for the next draw. textureBarrier/memoryBarrier pass to the driver's own barrier.
- Layouts: the driver keeps GENERAL attachments (fbfetch groundwork) and samples through GENERAL/SHADER_READ views already; the shipped ICD
  (libvulkan_intel.dylib) advertises VK_EXT_attachment_feedback_loop_layout but it is not needed for coherence on this path, the barrier is.
- Snapshot mode (previous behaviour) stays as a fallback: touch /private/tmp/xemtl-self-sample-snapshot (1 s, no reboot). Kill switch unchanged.
## Evidence / limits (offline only)
- Counters before (7e9219bf, WindowServer, per 10 s): ~10-12k encoders, 1.0-1.4k split refreshes, 1.7-2.3k pass-start copies => ~330 full-target copies/s; GPU busy 54-62% on vs 17.5% off.
- Load harness: `active (draw tracking 1, 17 draw methods)`, status rc=1 against installed driver.
- NOT proven: real-draw coherence (a barrier cannot fix reading and writing the same pixel inside ONE draw: that needs framebuffer fetch / snapshot) and busy%. Omnibox must be verified after install.
## Use
sudo bash install.sh install; reboot; bash verify-omnibox.sh; cat /private/tmp/xesnap-stats.WindowServer.* (mode barrier, selfbar, fail 0).
Rollback: sudo bash rollback.sh (restores 7e9219bf; reboot).
Success: omnibox clean AND util with xesnap on close to off (~17%). If stale tiles: touch the snapshot file (busy returns to ~55%).
