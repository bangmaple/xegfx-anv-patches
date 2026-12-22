#!/bin/bash
# wsstall-20261222: xesnap 20261222a (markfirst) replaces 20261221f (powait). No kext change (XeGfxAccel stays 0.1.31, Aux KC
# untouched). Nothing runs without sudo except "status".
#   bash install.sh status
#   sudo bash install.sh xesnap      xesnap.dylib 20261221f (53721ea6) -> 20261222a   (reboot = WindowServer restart)
#   sudo bash install.sh rollback    back to 20261221f from the backup                 (reboot)
# Runtime kill switch without reinstall (back to 20261221f behaviour, re-read once a second):
#   sudo touch /Library/GPUBundles/xemtl/disable-markfirst      (or touch /private/tmp/xemtl-markfirst-off)
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
D=/Library/GPUBundles/xemtl/xesnap.dylib
SAVE=/var/db/hp-wsstall-20261222
OLDF=53721ea6cf0afcaa3a52901f7903939c3dcea375652ad9fee775e90610f97c2c
XEMTL=6418657739348650
NEWX=$(awk '$2=="xesnap.dylib"{print $1}' "$HERE/SHA256SUMS")
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
name() { case "$1" in $OLDF) echo "20261221f (powait)";; $NEWX) echo "20261222a (markfirst)";; absent) echo absent;; *) echo other;; esac; }
curX=$(sha $D)
if [ "${1:-status}" = status ]; then
  echo "xesnap installed: ${curX:0:8} ($(name $curX))"
  for f in /private/tmp/xesnap-stats.WindowServer.*; do [ -f "$f" ] && sed 's/^[^|]*| //' "$f" | tr '|' '\n' | grep -E "powait|markfirst"; done 2>/dev/null || true
  exit 0
fi
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
put_xesnap() {  # new inode, never overwrite a mapped dylib in place
  cp "$1" "$D.new"; chown root:wheel "$D.new"; chmod 755 "$D.new"; mv -f "$D.new" "$D"
}
case "$1" in
xesnap)
  [ "$(sha "$HERE/xesnap.dylib")" = "$NEWX" ] || { echo "staged xesnap.dylib sha mismatch" >&2; exit 1; }
  [ "$curX" = "$OLDF" ] || { echo "installed xesnap is ${curX:0:8} ($(name $curX)), expected 53721ea6 (20261221f): not touched" >&2; exit 1; }
  [ "$(sha /Library/GPUBundles/XeMTLDriver.bundle/Contents/MacOS/XeMTLDriver | cut -c1-16)" = "$XEMTL" ] || { echo "XeMTLDriver is not 64186577: not touched" >&2; exit 1; }
  mkdir -p "$SAVE"; cp -p "$D" "$SAVE/xesnap.dylib.before-20261222a"
  put_xesnap "$HERE/xesnap.dylib"
  [ "$(sha $D)" = "$NEWX" ] || { echo "post-install sha mismatch: run rollback" >&2; exit 1; }
  echo "xesnap 20261222a installed (replaced 20261221f, backup $SAVE/xesnap.dylib.before-20261222a). Reboot to load it into WindowServer." ;;
rollback)
  [ "$(sha "$SAVE/xesnap.dylib.before-20261222a")" = "$OLDF" ] || { echo "no usable backup at $SAVE/xesnap.dylib.before-20261222a" >&2; exit 1; }
  put_xesnap "$SAVE/xesnap.dylib.before-20261222a"; echo "xesnap back to 20261221f. Reboot." ;;
*) echo "usage: bash $0 status | sudo bash $0 xesnap|rollback" >&2; exit 2 ;;
esac
