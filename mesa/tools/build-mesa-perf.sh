#!/bin/bash
# build-mesa-venc.sh: the encode-capable ANV (libvulkan_intel) for the IntelXe VideoToolbox encoders.
# Source: mesa-venc = Mesa bffd91947efc + NvGfx 5a19a73 mesa-macos/mesa-xegfx + ArrowWhatever 0033 + ThinkBook 0025/0027/0031
#         + Arc140T v1.0.0 ws-diskcache + igmd 0004 (internal-shaders stub, ported) + encode auto-enable (see patches/).
# usage: build-mesa-venc.sh <mesa-tree> <builddir> <out.dylib>   (tree from make-tree.sh)
set -euo pipefail
X=${X:-$HOME/hackintosh/src/video-encode}
SRC=$(cd "${1:?tree}" && pwd); B=${2:?builddir}; OUT=${3:?out}
mkdir -p "$(dirname "$B")" "$(dirname "$OUT")"; B=$(cd "$(dirname "$B")" && pwd)/$(basename "$B"); OUT=$(cd "$(dirname "$OUT")" && pwd)/$(basename "$OUT")
export PATH=$X/py312/bin:$X/venv/bin:/usr/bin:/bin:/usr/sbin:/sbin
export PYTHONPATH=$X/py312-site
export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
export CC=/usr/bin/clang CXX=/usr/bin/clang++ OBJC=/usr/bin/clang
export PKG_CONFIG_LIBDIR=$X/prefix/lib/pkgconfig:$X/sdk-pc
MIN=14.4
# no source paths in the binary (reproducible across build dirs)
MAP="-ffile-prefix-map=$SRC=mesa -ffile-prefix-map=$B=build"
rm -rf "$B"
python3 -m mesonbuild.mesonmain setup "$B" "$SRC" --native-file "$X/native-target.ini" --prefix=/Library/GPUBundles/xemtl/venc --libdir=lib \
  -Dbuildtype=release -Db_ndebug=true \
  "-Dc_args=-mmacosx-version-min=$MIN $MAP" "-Dcpp_args=-mmacosx-version-min=$MIN $MAP" "-Dobjc_args=-mmacosx-version-min=$MIN $MAP" \
  -Dc_link_args=-mmacosx-version-min=$MIN -Dcpp_link_args=-mmacosx-version-min=$MIN \
  -Dvulkan-drivers=intel -Dgallium-drivers= -Dplatforms= -Dtools= -Dllvm=disabled \
  -Dmesa-clc=auto -Dprecomp-compiler=auto -Dintel-internal-shaders=stub -Dintel-rt=disabled \
  -Dopengl=false -Dgles1=disabled -Dgles2=disabled -Degl=disabled -Dglx=disabled -Dglvnd=disabled -Dgbm=disabled \
  -Dvulkan-layers= -Dbuild-tests=false -Dexpat=enabled -Dzstd=disabled -Dlibunwind=disabled -Dlmsensors=disabled \
  -Dvalgrind=disabled -Dxlib-lease=disabled -Dgallium-rusticl=false -Dspirv-tools=disabled \
  -Dvideo-codecs=h264dec,h265dec,av1dec,vp9dec,h264enc,h265enc,av1enc
ninja -C "$B" src/intel/vulkan/libvulkan_intel.dylib
"$(dirname "$0")/relink-perf.sh" "$B" "$OUT" "${4:-/Library/GPUBundles/xemtl/libvulkan_intel_venc.dylib}"
codesign -f -s - "$OUT"
shasum -a 256 "$OUT"
