# xemtl-barrier-snap-20261220  (STAGED, NOT INSTALLED)

WTLIntelGfx plugin fixes 3d35d48 + 6290196 + 02ca433 (self-sampled render target reads a pre-pass copy, refreshed
at a texture barrier) layered on the installed XeMTL 4079b75a. Aimed at the Chrome rounded-clip/stale-tile glitch and
the cursor square (WindowServer sampling its own target; Intel render cache is not coherent with the sampler).

## What changed
- `XeMTLDriver.snap` = 4079b75a + ONE added LC_LOAD_WEAK_DYLIB `/Library/GPUBundles/xemtl/xesnap.dylib` (header bytes
  only: ncmds, sizeofcmds, 56-byte load command in existing free header room) + re-signed ad-hoc. Verified: all other
  bytes outside the code-signature blob are identical (all v3/icd/fmtlist/roots/didModify/422/planar/async patches kept).
  Weak: if the dylib is missing the plugin loads exactly as before.
- `xesnap.dylib` (src/xesnap.m) swizzles on XeMTLRenderCommandEncoder / XeMTLCommandBuffer:
  - renderCommandEncoderWithDescriptor: pass-start copy target->snapshot when the pass loads (LOAD) a target that was self-sampled before;
  - setFragmentTexture:atIndex: of the encoder's own target: creates (side table, no struct change) a private
    ShaderRead snapshot, refreshes it (end pass, vk copy target->snap via nvmtl_vk_cmd_copy_image, resume with LOAD of all
    attachments via setRenderPipelineState:) and binds the snapshot instead of the live target;
  - textureBarrier / memoryBarrierWithScope: (RenderTargets) refresh the snapshot (WTL nvmtlBarrierRefreshSnap).
  Hook sites in the installed binary: -[XeMTLRenderCommandEncoder setFragmentTexture:atIndex:] 0x55f90, textureBarrier 0x5d4d0,
  memoryBarrierWithScope:afterStages:beforeStages: 0x5d5d0, -[XeMTLCommandBuffer renderCommandEncoderWithDescriptor:] 0x7af60;
  calls exported nvmtl_vk_cmd_end_render 0x595b0, nvmtl_vk_cmd_copy_image 0xb1790. Ivar offsets (_cb 8 _target 16 _begun 40
  _resolve 48 _passSamples 56 _passDepth 68 _ps 1200 _visBuf 1256 _visActive 1280 _pass 1296, XeMTLTexture._parent/_viewParent/_baseLevel/_baseSlice)
  are read from the runtime and checked at load; end_render bytes and symbols are verified too: any mismatch => the dylib
  disables itself (stock behaviour) and logs once.
- Marker: `xemtl-barrier-snap-20261220` (in xesnap.dylib; log line "xemtl-barrier-snap-20261220: active").

## Kill switch (default ON)
`sudo touch /Library/GPUBundles/xemtl/disable-barrier-snap` or `touch /private/tmp/xemtl-barrier-snap-off`, then log out/in.
No boot-args.

## Deviations from WTL (honest list)
- No in-render-pass self-dependency / pipeline barrier (the render pass object cannot be patched from a dylib): passes that are not
  "plain" (depth/stencil, MSAA, resolve, visibility buffer, view/level/slice targets) are left unchanged (old behaviour).
- First self-sample in an encoder without a pass-start snapshot refreshes (end pass, copy, resume) rather than a barrier.
- setFragmentTextures:withRange: is not wrapped (WindowServer uses the single-texture call).
- Cost: a full-target copy per refresh and per pass start for targets that were self-sampled (same as WTL).

## Risk
Medium. WindowServer-critical path, untested on GPU (rules forbid load tests). Failure modes: black/garbled screen, WindowServer crash loop.

## Proven offline
- codesign -v both files; otool -L shows weak xesnap.dylib; header-only byte diff (49 header bytes + signature blob).
- Old markers present (icd-perf-apps, xemtl-no-fastset, xemtl-no-rohost, XEMTL_ASYNC, xemtl-no-tile4).
- Offline load test (tools/ld.c, no rendering, no GPU work): dylib injected, installed binary dlopen'ed: dylib finds all anchors and reports
  `active` (status rc=1) against the real 4079b75a. Not proven: any behaviour under real draws.

## Install (user, sudo) / test
    sudo bash install.sh install      # refuses unless installed sha is 4079b75a; backup /var/db/hp-xemtl-barrier-snap/
    # then log out and back in (or reboot). Check: log show --last 5m --predicate 'eventMessage contains "xemtl-barrier-snap"'
    bash install.sh status
Test: Chrome omnibox dropdown, rounded clips, Facebook reactions, profile picker, cursor square; calround/clipcmp tools in
~/hackintosh/usb/gpu-glitch-20261218/tools. Compare with the kill switch on.
Broken (WindowServer crash, black screen, new glitches): boot the OCSAFE/HP profile, `sudo bash rollback.sh`, log out/in.
Rollback restores 4079b75a from the backup and removes the dylib.
