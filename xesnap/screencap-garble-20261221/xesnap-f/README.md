# xesnap 20261221f (freeze-pageoff-20261221)

Fixes the random 1-3 s WindowServer freezes caused by xesnap 20261221e "earlymark".

Root cause (proven, /tmp/freeze-sample2/ws-sample.txt + /tmp/xemtl.log "ws late" [57]-[64]):
earlymark called nvmtl_vk_po_current at commit, so the accelerator held a page-off cache as current while the command
buffer's marks were still pending. A CPU lock of that surface (IOSurface::lockSurface holds the surface mutex, then
synchronize_device_caches -> nvXePoControl -> nvXePoPageoff -> nvSurfWaitComplete) then waited up to x13_ms (1000 ms) for
the mark. The plugin worker that releases the mark (nvmtl_ws_part_landed -> nvmtlTryPoCurrent) blocked on the texture
monitor held by WindowServer inside -[XeMTLTexture nvmtlSurfaceIn] -> IOSurfaceLock: a cycle broken only by the timeout.

Fix: earlymark removed. powait: a WindowServer command buffer that renders into a page-off surface (nvmtl_po_root + _po)
gets a completed handler and is waited for (<= 500 ms) right after commit, before any CPU lock can follow. The plugin's own
completion-time po_current then runs with no marks pending, so a later lock pages off without waiting and the capture gets
composited pixels. Only ~1.3 % of WindowServer command buffers (464 of 36011) render into page-off surfaces.

Kill switches: /Library/GPUBundles/xemtl/disable-powait, /private/tmp/xemtl-powait-off. Stopgap (declared): 3 waits over
500 ms turn powait off in the process (log "powait off in this process"). Stats: `bash install.sh status`.

Install: `sudo bash install.sh xesnap`, then reboot. Rollback: `sudo bash install.sh rollback`, reboot.
