#!/bin/sh
# make-tree.sh <mesa-bffd9194.tar.gz> <out-dir> [last-patch-number]
# Builds the HP ProBook 4 G1i ANV source tree: Mesa bffd91947efc (26.3.0-devel) + patches/ in order.
#   01-14 = the base series of the installed XeGfx ANV (NvGfx 5a19a73 macos/xegfx, ArrowWhatever 0033, ThinkBook 0025/0027/0031,
#           ws-diskcache, igmd 0004 stub, upstream encode fixes, encode auto-enable)
#   15-16 = perf v1 (webgl-perf), 17 = big-BO reuse (browser-gpu), 18 = gpu-shader v2 (installed lib cfe72216), 19 = v3 HiZ clear 1.0 (e0de2130),
#   20 = v4: Mesa 26.3 fixes (794086e5), list in patches/20-PICKS.txt
# Stop early with last-patch-number (e.g. 18 for the v2 tree).
set -eu
TGZ=${1:?mesa tarball}; T=${2:?out-dir}; LAST=${3:-99}
P=$(cd "$(dirname "$0")" && pwd)/patches
[ ! -e "$T" ] || { echo "$T exists" >&2; exit 1; }
mkdir -p "$T"; tar xzf "$TGZ" -C "$T" --strip-components 1
cd "$T"
for f in "$P"/[0-9][0-9]-*.patch; do
  n=$(basename "$f" | cut -c1-2); [ "$n" -le "$LAST" ] || break
  case "$f" in
    *arc-ws-diskcache*) patch -p0 --forward -s src/util/disk_cache_os.c < "$f" ;;
    # its two anv_internal_kernels.c hunks do not apply at this base; 14-local-venc carries the equivalent stub
    *igmd-0004-stub*)   patch -p1 --forward -s < "$f" || true; rm -f src/intel/vulkan/anv_internal_kernels.c.rej ;;
    # 20 has one more leading path component (made against a tree with mesa/ as a subfolder)
    *20-anv-next*)      patch -p2 -F0 --forward -s < "$f" ;;
    *)                  patch -p1 --forward -s < "$f" ;;
  esac
done
find . \( -name '*.orig' -o -name '*.rej' \) -delete
echo "tree ready: $T"
