#!/bin/bash
# gpu-perf-20261221c: replace the xesnap copy-snapshot dylib 7e9219bf with the in-pass-barrier build (snapshot copies off by default). XeMTLDriver is NOT touched.
#   sudo bash install.sh install | rollback ; bash install.sh status (no sudo)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
D=/Library/GPUBundles/xemtl/xesnap.dylib; B=/Library/GPUBundles/XeMTLDriver.bundle/Contents/MacOS/XeMTLDriver
SAVE=/var/db/hp-gpu-perf-20261221c; OLD=7e9219bf2760db1a; DRV=6418657739348650
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
NEW=$(awk '/ xesnap.dylib$/{print $1}' "$HERE/SHA256SUMS")
cur=$(sha $D)
case "${1:-}" in
status) echo "xesnap.dylib ${cur:0:8} ($([ "${cur:0:16}" = $OLD ] && echo gpu-perf-20261221 || { [ "$cur" = "$NEW" ] && echo gpu-perf-20261221c || echo other; }))"
  echo "XeMTLDriver $(sha $B | cut -c1-8) (expected ${DRV:0:8})"; exit 0;;
esac
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
case "${1:-}" in
install)
  [ "$(sha "$HERE/xesnap.dylib")" = "$NEW" ] || { echo "staged sha mismatch" >&2; exit 1; }
  [ "${cur:0:16}" = $OLD ] || { echo "installed xesnap.dylib is ${cur:0:8}, expected 7e9219bf: refusing" >&2; exit 1; }
  [ "$(sha $B | cut -c1-16)" = $DRV ] || { echo "XeMTLDriver is not the barrier-snap build 64186577: refusing" >&2; exit 1; }
  codesign -v "$HERE/xesnap.dylib"
  mkdir -p $SAVE; [ -f $SAVE/xesnap.dylib.7e9219bf ] || cp -p $D $SAVE/xesnap.dylib.7e9219bf
  [ "$(sha $SAVE/xesnap.dylib.7e9219bf | cut -c1-16)" = $OLD ] || { echo "backup sha wrong" >&2; exit 1; }
  # never overwrite a mapped, signed dylib in place (running processes would fault on their code pages): new inode, then rename
  cp "$HERE/xesnap.dylib" $D.new && chown root:wheel $D.new && chmod 755 $D.new && mv -f $D.new $D
  [ "$(sha $D)" = "$NEW" ] || { echo "post-install sha mismatch" >&2; exit 1; }
  echo "installed. Backup: $SAVE/xesnap.dylib.7e9219bf"
  echo "NEXT: reboot (WindowServer keeps the old dylib until it restarts): processes already running keep the old dylib. Verify: bash verify-omnibox.sh. Snapshot fallback: touch /private/tmp/xemtl-self-sample-snapshot (takes effect within 1 s). Kill switch unchanged."
  echo "Counters: cat /private/tmp/xesnap-stats.WindowServer.*  (rewritten every 10 s); log: log show --last 2m --info --debug --style compact --predicate 'eventMessage contains \"xemtl-barrier-snap-20261221b:\"'";;
rollback)
  src=$SAVE/xesnap.dylib.7e9219bf; [ -f $src ] || src="$HERE/orig/xesnap.dylib.7e9219bf"
  [ "$(sha $src | cut -c1-16)" = $OLD ] || { echo "rollback source sha wrong ($src)" >&2; exit 1; }
  cp "$src" $D.new && chown root:wheel $D.new && chmod 755 $D.new && mv -f $D.new $D
  [ "$(sha $D | cut -c1-16)" = $OLD ] || { echo "post-restore sha mismatch" >&2; exit 1; }
  echo "restored xesnap.dylib 7e9219bf. NEXT: reboot (WindowServer keeps the old dylib until it restarts).";;
*) echo "usage: install.sh install|rollback|status" >&2; exit 2;;
esac
