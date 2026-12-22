#!/bin/bash
# freeze-pageoff-20261221 fix: xesnap 20261221f (powait replaces earlymark; lockwait kept). XeGfxAccel stays 0.1.31 (no kext
# change). earlymark marked a page-off copy current while its marks were still pending, so a CPU lock (IOSurface mutex held)
# waited up to 1000 ms for a mark the plugin worker could not release (worker blocked on the same texture/surface): freezes.
# powait instead waits at commit (<=500 ms) for command buffers that render into a page-off surface; no pending marks at lock. Nothing runs without sudo except "status".
#   bash install.sh status
#   sudo bash install.sh xesnap      xesnap.dylib 20261221e (559552e2), d (48b02490) or c (e71436ed) -> 20261221f   (reboot = WindowServer restart)
#   sudo bash install.sh rollback    back to the xesnap that was replaced   (reboot)
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
D=/Library/GPUBundles/xemtl/xesnap.dylib
SAVE=/var/db/hp-screencap-garble-20261221
OLDD=48b0249080d9bc875ab1dac3acbc34ca364e455de8b83fb07d6bdd2e95c4e9a7
OLDE=559552e2c48cb0d05440e3dc3624756dd19c89da4dbdc1f4a8b57c0725f74ca2
OLDC=e71436edbe7522d5b2d0e1c0a6bef0dee4c0693d2d3e6434d8ac206dba843412
XEMTL=6418657739348650
NEWX=$(awk '$2=="xesnap.dylib"{print $1}' "$HERE/SHA256SUMS")
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
name() { case "$1" in $OLDC) echo "20261221c";; $OLDD) echo "20261221d (lockwait)";; $OLDE) echo "20261221e (earlymark: freezes)";; $NEWX) echo "20261221f (powait+lockwait)";; absent) echo absent;; *) echo other;; esac; }
curX=$(sha $D)
if [ "${1:-status}" = status ]; then
  echo "xesnap installed: ${curX:0:8} ($(name $curX))"
  echo "loaded accel: $(kextstat -l -b org.watchthelight.XeGfxAccel 2>/dev/null | grep -o "(0\.[0-9.]*)" | head -1)"
  for f in /private/tmp/xesnap-stats.WindowServer.*; do [ -f "$f" ] && sed 's/^[^|]*| //' "$f"; done 2>/dev/null || true
  exit 0
fi
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
put_xesnap() {  # $1 source dylib: new inode, never overwrite a mapped dylib in place
  cp "$1" "$D.new"; chown root:wheel "$D.new"; chmod 755 "$D.new"; mv -f "$D.new" "$D"
}
case "$1" in
xesnap)
  [ "$(sha "$HERE/xesnap.dylib")" = "$NEWX" ] || { echo "staged xesnap.dylib sha mismatch" >&2; exit 1; }
  [ "$curX" = "$OLDE" ] || [ "$curX" = "$OLDD" ] || [ "$curX" = "$OLDC" ] || { echo "installed xesnap is ${curX:0:8} ($(name $curX)), expected 559552e2 (e), 48b02490 (d) or e71436ed (c): not touched" >&2; exit 1; }
  [ "$(sha /Library/GPUBundles/XeMTLDriver.bundle/Contents/MacOS/XeMTLDriver | cut -c1-16)" = "$XEMTL" ] || { echo "XeMTLDriver is not 64186577: not touched" >&2; exit 1; }
  mkdir -p "$SAVE"; cp -p "$D" "$SAVE/xesnap.dylib.before-f"
  put_xesnap "$HERE/xesnap.dylib"
  [ "$(sha $D)" = "$NEWX" ] || { echo "post-install sha mismatch: run rollback" >&2; exit 1; }
  echo "xesnap 20261221f installed (replaced ${curX:0:8}, backup $SAVE/xesnap.dylib.before-f). Reboot to load it into WindowServer." ;;
rollback)
  b=$(sha "$SAVE/xesnap.dylib.before-f")
  [ "$b" = "$OLDE" ] || [ "$b" = "$OLDD" ] || [ "$b" = "$OLDC" ] || { echo "no usable backup at $SAVE/xesnap.dylib.before-f" >&2; exit 1; }
  put_xesnap "$SAVE/xesnap.dylib.before-f"; echo "xesnap back to $(name $b). Reboot." ;;
*) echo "usage: bash $0 status | sudo bash $0 xesnap|rollback" >&2; exit 2 ;;
esac
