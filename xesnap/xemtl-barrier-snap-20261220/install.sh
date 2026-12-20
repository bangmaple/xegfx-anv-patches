#!/bin/bash
# xemtl-barrier-snap-20261220: 4079b75a XeMTLDriver + weak LC_LOAD_DYLIB xesnap.dylib (self-read snapshot for WindowServer)
#   sudo bash install.sh install | rollback ; bash install.sh status (no sudo)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
B=/Library/GPUBundles/XeMTLDriver.bundle/Contents/MacOS/XeMTLDriver; D=/Library/GPUBundles/xemtl/xesnap.dylib
SAVE=/var/db/hp-xemtl-barrier-snap; ORIG=4079b75ab5f96c3e
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
NEW=$(awk '/XeMTLDriver.snap$/{print $1}' "$HERE/SHA256SUMS"); DY=$(awk '/xesnap.dylib$/{print $1}' "$HERE/SHA256SUMS")
cur=$(sha $B)
case "${1:-}" in
status) echo "installed XeMTLDriver ${cur:0:8} ($([ "${cur:0:16}" = $ORIG ] && echo stock-4079b75a || { [ "$cur" = "$NEW" ] && echo barrier-snap || echo other; }))"; echo "dylib $(sha $D | cut -c1-8)"
  ls /Library/GPUBundles/xemtl/disable-barrier-snap /private/tmp/xemtl-barrier-snap-off 2>/dev/null | sed 's/^/kill switch present: /' || true; exit 0;;
esac
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
case "${1:-}" in
install)
  [ "$(sha "$HERE/XeMTLDriver.snap")" = "$NEW" ] && [ "$(sha "$HERE/xesnap.dylib")" = "$DY" ] || { echo "staged sha mismatch" >&2; exit 1; }
  [ "${cur:0:16}" = $ORIG ] || { echo "installed XeMTLDriver is ${cur:0:8}, expected 4079b75a: refusing" >&2; exit 1; }
  codesign -v "$HERE/XeMTLDriver.snap" "$HERE/xesnap.dylib"
  mkdir -p $SAVE; [ -f $SAVE/XeMTLDriver.4079b75a ] || cp -p $B $SAVE/XeMTLDriver.4079b75a
  [ "$(sha $SAVE/XeMTLDriver.4079b75a | cut -c1-16)" = $ORIG ] || { echo "backup sha wrong" >&2; exit 1; }
  mkdir -p /Library/GPUBundles/xemtl
  install -o root -g wheel -m 755 "$HERE/xesnap.dylib" $D       # dylib first: the binary only weak-links it
  install -o root -g wheel -m 755 "$HERE/XeMTLDriver.snap" $B
  [ "$(sha $B)" = "$NEW" ] && [ "$(sha $D)" = "$DY" ] || { echo "post-install sha mismatch" >&2; exit 1; }
  echo "installed. Backup: $SAVE/XeMTLDriver.4079b75a"
  echo "NEXT: log out and back in (or reboot) so WindowServer reloads the plugin; do NOT restart WindowServer by hand."
  echo "Off switch (no reinstall): sudo touch /Library/GPUBundles/xemtl/disable-barrier-snap  (or touch /private/tmp/xemtl-barrier-snap-off), then log out/in.";;
rollback)
  [ -f $SAVE/XeMTLDriver.4079b75a ] || { echo "no backup in $SAVE" >&2; exit 1; }
  [ "$(sha $SAVE/XeMTLDriver.4079b75a | cut -c1-16)" = $ORIG ] || { echo "backup sha wrong" >&2; exit 1; }
  install -o root -g wheel -m 755 $SAVE/XeMTLDriver.4079b75a $B; rm -f $D
  [ "$(sha $B | cut -c1-16)" = $ORIG ] || { echo "post-restore sha mismatch" >&2; exit 1; }
  echo "restored $(sha $B | cut -c1-8). NEXT: log out and back in (or reboot).";;
*) echo "usage: install.sh install|rollback|status" >&2; exit 2;;
esac
