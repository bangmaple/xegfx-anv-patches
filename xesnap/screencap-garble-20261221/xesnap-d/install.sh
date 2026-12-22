#!/bin/bash
# screencap-garble-20261221 fix: xesnap 20261221d (lockwait) + XeGfxAccel 0.1.31 (selector 14). Nothing runs without sudo
# except "status". One change per boot is the house rule: install accel first, reboot, then xesnap, reboot (or the
# reverse -- each half is inert without the other: xesnap d without selector 14 logs "-- off" and behaves as c).
#   bash install.sh status
#   sudo bash install.sh xesnap         xesnap.dylib e71436ed (c) -> 20261221d   (takes effect when WindowServer restarts = reboot)
#   sudo bash install.sh accel          XeGfxAccel 0.1.30 (60a44b04) -> 0.1.31, Aux KC rebuilt and verified   (reboot)
#   sudo bash install.sh rollback-xesnap | rollback-accel
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
D=/Library/GPUBundles/xemtl/xesnap.dylib
LE=/Library/Extensions; AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc
SAVE=/var/db/hp-screencap-garble-20261221
OLDX=e71436edbe7522d5b2d0e1c0a6bef0dee4c0693d2d3e6434d8ac206dba843412
OLDA=60a44b046b1bbb8e7f0e7a3a272e5050f505a6c42ecbb37ebb914fea38aa8be7
XEMTL=6418657739348650
NEWX=$(awk '$2=="xesnap.dylib"{print $1}' "$HERE/SHA256SUMS")
NEWA=$(awk '$2=="accel/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel"{print $1}' "$HERE/SHA256SUMS")
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
name() { case "$1" in $OLDX) echo "20261221c";; $NEWX) echo "20261221d (lockwait)";; $OLDA) echo "0.1.30";; $NEWA) echo "0.1.31 (sel14)";; absent) echo absent;; *) echo other;; esac; }
curX=$(sha $D); curA=$(sha $LE/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel)
if [ "${1:-status}" = status ]; then
  echo "xesnap installed: ${curX:0:8} ($(name $curX)); accel installed: ${curA:0:8} ($(name $curA))"
  echo "loaded accel: $(kextstat -l -b org.watchthelight.XeGfxAccel 2>/dev/null | grep -o "(0\.[0-9.]*)" | head -1)"
  for f in /private/tmp/xesnap-stats.WindowServer.*; do [ -f "$f" ] && sed 's/.*| //' "$f"; done 2>/dev/null || true
  exit 0
fi
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
[ "$(sha "$HERE/xesnap.dylib")" = "$NEWX" ] || { echo "staged xesnap.dylib sha mismatch" >&2; exit 1; }
[ "$(sha "$HERE/accel/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel")" = "$NEWA" ] || { echo "staged accel sha mismatch" >&2; exit 1; }
mkdir -p "$SAVE"
check_kc() {  # $1 accel version
  local out; out=$(kmutil inspect -a x86_64 -A /private/tmp/AuxKC.new 2>&1) || { echo "kmutil inspect failed: live Aux KC untouched" >&2; return 1; }
  for pair in "org.watchthelight.XeGfx 0.0.55" "org.watchthelight.XeGfxDisplay 0.7.13" "org.watchthelight.XeGfxAccel $1"; do
    id=${pair% *}; v=${pair#* }
    printf '%s\n' "$out" | grep -E "(^|[^A-Za-z0-9.])${id//./\\.}([^A-Za-z0-9]|$)" | grep -qF "$v" || { echo "new Aux KC lacks $id $v: live Aux KC untouched" >&2; return 1; }
  done
}
rebuild_aux() {
  rm -f /private/tmp/AuxKC.new
  kmutil create -n aux --volume-root / --allow-missing-kdk \
    -B /System/Library/KernelCollections/BootKernelExtensions.kc \
    -S /System/Library/KernelCollections/SystemKernelExtensions.kc \
    --repository /Library/Extensions -A /private/tmp/AuxKC.new -z
  check_kc "$1" || return 1
  ditto --noextattr /private/tmp/AuxKC.new "$AUX"; echo "Aux KC rebuilt and verified (XeGfxAccel $1)"
}
put_accel() {  # $1 source kext
  rm -rf "$LE/XeGfxAccel.kext"; ditto --noextattr "$1" "$LE/XeGfxAccel.kext"
  chown -R root:wheel "$LE/XeGfxAccel.kext"; chmod -R go-w "$LE/XeGfxAccel.kext"
}
put_xesnap() {  # $1 source dylib: new inode, never overwrite a mapped dylib in place
  cp "$1" "$D.new"; chown root:wheel "$D.new"; chmod 755 "$D.new"; mv -f "$D.new" "$D"
}
case "$1" in
xesnap)
  [ "$curX" = "$OLDX" ] || { echo "installed xesnap is ${curX:0:8} ($(name $curX)), expected e71436ed (20261221c): not touched" >&2; exit 1; }
  [ "$(sha /Library/GPUBundles/XeMTLDriver.bundle/Contents/MacOS/XeMTLDriver | cut -c1-16)" = "$XEMTL" ] || { echo "XeMTLDriver is not 64186577: not touched" >&2; exit 1; }
  cp -p "$D" "$SAVE/xesnap.dylib.e71436ed"
  put_xesnap "$HERE/xesnap.dylib"
  [ "$(sha $D)" = "$NEWX" ] || { echo "post-install sha mismatch: run rollback-xesnap" >&2; exit 1; }
  echo "xesnap 20261221d installed (backup $SAVE/xesnap.dylib.e71436ed). Reboot to load it into WindowServer." ;;
accel)
  [ "$curA" = "$OLDA" ] || { echo "installed accel is ${curA:0:8} ($(name $curA)), expected 60a44b04 (0.1.30): not touched" >&2; exit 1; }
  rm -rf "$SAVE/XeGfxAccel.kext.0.1.30"; ditto --noextattr "$LE/XeGfxAccel.kext" "$SAVE/XeGfxAccel.kext.0.1.30"
  put_accel "$HERE/accel/XeGfxAccel.kext"
  if ! rebuild_aux 0.1.31; then put_accel "$SAVE/XeGfxAccel.kext.0.1.30"; echo "restored 0.1.30 in $LE (Aux KC untouched)" >&2; exit 1; fi
  echo "XeGfxAccel 0.1.31 installed (backup $SAVE/XeGfxAccel.kext.0.1.30). Reboot to load." ;;
rollback-xesnap)
  [ "$(sha "$SAVE/xesnap.dylib.e71436ed")" = "$OLDX" ] || { echo "no backup at $SAVE/xesnap.dylib.e71436ed" >&2; exit 1; }
  put_xesnap "$SAVE/xesnap.dylib.e71436ed"; echo "xesnap back to 20261221c. Reboot." ;;
rollback-accel)
  [ "$(sha "$SAVE/XeGfxAccel.kext.0.1.30/Contents/MacOS/XeGfxAccel")" = "$OLDA" ] || { echo "no backup at $SAVE/XeGfxAccel.kext.0.1.30" >&2; exit 1; }
  put_accel "$SAVE/XeGfxAccel.kext.0.1.30"; rebuild_aux 0.1.30 || exit 1; echo "XeGfxAccel back to 0.1.30. Reboot." ;;
*) echo "usage: bash $0 status | sudo bash $0 xesnap|accel|rollback-xesnap|rollback-accel" >&2; exit 2 ;;
esac
