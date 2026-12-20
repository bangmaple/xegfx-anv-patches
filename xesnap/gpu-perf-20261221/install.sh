#!/bin/bash
# gpu-perf-20261221: replace xesnap.dylib 3525ccde with the narrowed/counting build. XeMTLDriver is NOT touched.
#   sudo bash install.sh install | rollback ; bash install.sh status (no sudo)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
D=/Library/GPUBundles/xemtl/xesnap.dylib; B=/Library/GPUBundles/XeMTLDriver.bundle/Contents/MacOS/XeMTLDriver
SAVE=/var/db/hp-gpu-perf-20261221; OLD=3525ccde2a2a7d47; DRV=6418657739348650
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
NEW=$(awk '/ xesnap.dylib$/{print $1}' "$HERE/SHA256SUMS")
cur=$(sha $D)
case "${1:-}" in
status) echo "xesnap.dylib ${cur:0:8} ($([ "${cur:0:16}" = $OLD ] && echo 20261220-3525ccde || { [ "$cur" = "$NEW" ] && echo gpu-perf-20261221 || echo other; }))"
  echo "XeMTLDriver $(sha $B | cut -c1-8) (expected ${DRV:0:8})"; exit 0;;
esac
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
case "${1:-}" in
install)
  [ "$(sha "$HERE/xesnap.dylib")" = "$NEW" ] || { echo "staged sha mismatch" >&2; exit 1; }
  [ "${cur:0:16}" = $OLD ] || { echo "installed xesnap.dylib is ${cur:0:8}, expected 3525ccde: refusing" >&2; exit 1; }
  [ "$(sha $B | cut -c1-16)" = $DRV ] || { echo "XeMTLDriver is not the barrier-snap build 64186577: refusing" >&2; exit 1; }
  codesign -v "$HERE/xesnap.dylib"
  mkdir -p $SAVE; [ -f $SAVE/xesnap.dylib.3525ccde ] || cp -p $D $SAVE/xesnap.dylib.3525ccde
  [ "$(sha $SAVE/xesnap.dylib.3525ccde | cut -c1-16)" = $OLD ] || { echo "backup sha wrong" >&2; exit 1; }
  # never overwrite a mapped, signed dylib in place (running processes would fault on their code pages): new inode, then rename
  cp "$HERE/xesnap.dylib" $D.new && chown root:wheel $D.new && chmod 755 $D.new && mv -f $D.new $D
  [ "$(sha $D)" = "$NEW" ] || { echo "post-install sha mismatch" >&2; exit 1; }
  echo "installed. Backup: $SAVE/xesnap.dylib.3525ccde"
  echo "NEXT: log out and back in (or reboot): processes already running keep the old dylib. Kill switch unchanged (touch /private/tmp/xemtl-barrier-snap-off)."
  echo "Counters: log show --last 2m --predicate 'eventMessage contains \"xemtl-barrier-snap-20261221:\"' --style compact";;
rollback)
  src=$SAVE/xesnap.dylib.3525ccde; [ -f $src ] || src="$HERE/orig/xesnap.dylib.3525ccde"
  [ "$(sha $src | cut -c1-16)" = $OLD ] || { echo "rollback source sha wrong ($src)" >&2; exit 1; }
  cp "$src" $D.new && chown root:wheel $D.new && chmod 755 $D.new && mv -f $D.new $D
  [ "$(sha $D | cut -c1-16)" = $OLD ] || { echo "post-restore sha mismatch" >&2; exit 1; }
  echo "restored xesnap.dylib 3525ccde. NEXT: log out and back in (or reboot).";;
*) echo "usage: install.sh install|rollback|status" >&2; exit 2;;
esac
