# xegfx-anv-patches: Mesa ANV performance patches and XeMTL patch tools for XeGfx (HP ProBook 4 G1i)

Userland half of the XeGfx setup on an HP ProBook 4 G1i (Arrow Lake-H, Intel Arc 140T). The kernel half is the
`hp-probook-4-g1i` branch of <https://github.com/bangmaple/WTLNvidiaGfx>. The whole machine setup is in
<https://github.com/bangmaple/HP-PROBOOK-4-G1i-HACKINTOSH>.

This is a patch repository, not a Mesa fork: the series applies to the pristine Mesa source archive of commit
`bffd91947efc1932da99aca69fc540d6d4201b0c` (26.3.0-devel, https://gitlab.freedesktop.org/mesa/mesa), sha256 of the
archive `3a2bd89144819db99417f0b9c72989c52b81ee32c87a87becda0ce0efb7673c6`.

## Mesa ANV (`mesa/`)

```
sh mesa/make-tree.sh mesa-bffd9194.tar.gz work/mesa        # all patches (v4)
sh mesa/make-tree.sh mesa-bffd9194.tar.gz work/mesa 19     # stop after 19 (v3); 18 = v2
mesa/tools/build-mesa-perf.sh work/mesa work/build out/libvulkan_intel_perf.dylib /Library/GPUBundles/xemtl/libvulkan_intel_perf.dylib
```

The tree must be named `mesa` and the build dir must be its sibling: the build maps source paths with
`-ffile-prefix-map`, and other names change assert strings and the hash. `build-mesa-perf.sh` expects a Python 3.12 +
meson venv, the patched libdrm prefix and `native-target.ini` under `X=` (set `X=` or edit the default at the top of the script).

| # | Patch | Origin | What it does |
|---|---|---|---|
| 01-02 | nvgfx-5a19a73-mesa-macos / -xegfx | NvGfx `5a19a73` `gpu/userland/patches` (watchthelight) | Mesa on macOS, ANV on the XeGfx kernel driver |
| 03 | aw-0033 | ArrowWhatever (github.com/Mountainatic/ArrowWhatever) | XeMTL explicit residency, push of read-only SSBO data and constants |
| 04-06 | tb-0025, tb-0027, tb-0031 | ThinkBook 14 G7 project (github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh) | ANV fixes for XeMTL clients |
| 07 | arc-ws-diskcache | Arc 140T v1.0.0 package (github.com/change-48/HONOR-MagicBook-Art-14-2025-Hackintosh) | WindowServer shader disk cache path |
| 08 | igmd-0004-stub | intel-gpu-macos-driver `235a2f6` (Yusuf İhsan Kılınç, MIT) | internal-shaders stub (partly; 14 carries the rest) |
| 09-13 | upstream-* | Mesa upstream commits 1ec6fea5, b88f9501, 48776e71, 246eb5bb, 575c685f | HEVC BRC, H.264 intra row store, HEVC 10-bit encode fixes |
| 14 | local-venc | ours | video encode auto-enable, internal-shaders stub at this base |
| 15 | anv-dynbuf-push-only | ours | dynamic buffers with bindless access never take a binding-table slot; offset-only rebinds skip re-emitting the table. Draw-heavy WebGL 2.1-2.6x draws/s |
| 16 | anv-batch-bo-no-slab | ours | batch-pool BOs are not slab entries, so freed batches are reused instead of gem_create+mmap every frame |
| 17 | anv-big-bo-reuse | ours | the last release of a private BO >= 8 MB parks it for 1.5 s (max 32 BOs / 2 GiB) for an exact-size reuse |
| 18 | anv-gpu-shader (v2) | ours | 64bpp storage-image detiling rule only with int64 atomics, compute BLORP clears for big linear images, Tile4 linear shadow for linear render targets |
| 19 | anv-v3-hiz-clear-1 | ours | HiZ clear value 1.0 for all depth images (every XeMTL client clears depth to 1.0), so MSAA depth clears are fast |
| 20 | anv-next-20261223 (v4) | Mesa 26.3 branch and main; per commit in `mesa/patches/20-PICKS.txt` | 63 upstream fixes (ANV, Intel compiler, NIR/SPIR-V); 60 merged by git, 3 ported by hand |

Builds of this tree used on the machine: v2 `cfe72216e0205565d379eb7593e0ccfbc73c65c07f6127e4707d7a01548eaeaa`,
v3 (installed before v4)
`e0de21303ae03d7f57aace52606c781e5777331c12090b29f8a1b2ce2344b36f`.
v4 (2026-12-23), sha256 `794086e570adde399f1d32a966d0128237b217f33890dcf7218a44ebed9f043c`, **is now the installed**
`libvulkan_intel_perf.dylib` (checked by hash). Only apps in `icd-perf-apps` (Google Chrome) load it; WindowServer and
all other apps use another library without these fixes. Before the install: two trees gave the same hash, 13 of 13 Mesa
unit test suites and 13 of 13 off-screen GPU checks passed, and drawbench showed no measurable speed difference.
No bug seen on this machine has been traced to any of the fixes. Chrome use, sleep/wake and video have no written result.

`make-tree.sh` was checked to give a tree identical to the one those builds came from.

`libdrm/patches/` holds the libdrm series of the same prefix (libdrm `b97cbde`: NvGfx 5a19a73 macos/xegfx,
ArrowWhatever 0032, ThinkBook 0014).

## XeMTL patch tools (`xemtl/`)

`patch_xemtl_v3.py` applies deterministic binary patches to an existing XeMTLDriver (base sha256 prefix `4acde32e`);
the asm caves are in `*.s`. The driver binary itself is not in this repository. Three independent features:
`--icd` (per-app Vulkan ICD from `/Library/GPUBundles/xemtl/icd-perf-apps`, `XEMTL_ICD_LIB` still wins),
`--fmtlist` (VkImageFormatListCreateInfo for private textures in every process, so non-zero colour clears are fast),
`--roots` (amortized IOSurface roots sweep: 1210 us -> 56 us per texture at 10000 live surfaces).
`python3 -I xemtl/patch_xemtl_v3.py --icd --fmtlist --roots IN OUT && codesign -f -s - OUT`.
`fltest.m` and `surfroots.m` are the test programs.

## xesnap plugin (`xesnap/`)

`xesnap.dylib` is loaded by the patched XeMTLDriver through one weak `LC_LOAD_WEAK_DYLIB` (`tools/patch_snap.py` adds it).
It swizzles XeMTLRenderCommandEncoder / XeMTLCommandBuffer so that a render target the pass also samples is handled correctly
(the Intel render cache is not coherent with the sampler: stale tiles in Chrome rounded clips, a cursor square). One directory
per iteration, each with README, `src/xesnap.m`, `build.sh` and install/rollback scripts:

| Directory | Approach |
|---|---|
| `xemtl-barrier-snap-20261220` | sample a private snapshot of the target, refreshed at a texture barrier |
| `gpu-perf-20261221` | copy at pass start only while the target is still being sampled |
| `gpu-perf-20261221b` | draw tracking, barrier copies only the dirty rectangle |
| `gpu-perf-20261221c` | in-pass pipeline barrier instead of copies (snapshot kept as fallback) |
| `screencap-garble-20261221/xesnap-d` | "lockwait" for banded full-display screenshots; needs XeGfxAccel 0.1.31. Did not work live |
| `screencap-garble-20261221/xesnap-e` | "earlymark": mark the page-off copy current at commit. Caused random 1-3 s WindowServer freezes |
| `screencap-garble-20261221/xesnap-f` | "powait": earlymark removed, wait after commit. Stopgap: about 20 ms main-thread stalls (max 247 ms) |
| `wsstall-20261222/xesnap-20261222a` | "markfirst": release the surface mark before the surface lock is taken. Running; effect unverified |

Status 2026-12-22: the installed `xesnap.dylib` is 20261222a
(sha256 `1c81bba314365c903c72ab9fac6e3bb817138507e3340f758362e8fd16d94b05`), with XeGfxAccel 0.1.31
(source in [WTLNvidiaGfx](https://github.com/bangmaple/WTLNvidiaGfx), branch `hp-probook-4-g1i`). The kit READMEs were
written when each build was staged, so "not installed" in them describes that moment. For 20261222a the stall drop and
the absence of the black band are not yet verified. Earlier dylib sha256: d `48b02490...`, e `559552e2...`,
f `53721ea6...` (full values in each kit's `SHA256SUMS`, where present).

Neither the built dylib nor the patched XeMTLDriver is committed. `xemtl/roundclip-tools/` holds the Metal test programs
used to reproduce the glitch.

## License

Each patch is under the license of the files it changes (Mesa and libdrm: MIT, see the Mesa source). Third-party
patches keep their authors' credit and license as listed above. The scripts and tools written for this repository
are MIT (`LICENSE`).
