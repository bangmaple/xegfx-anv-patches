#!/bin/bash
# Passive check after reboot (no sudo, no load). 1) mode+counters  2) manual omnibox check  3) A/B busy via kill switch (optional, user-driven)
echo "== counters (mode must be 'barrier', selfbar>0 when something self-samples, fail 0)"
for f in /private/tmp/xesnap-stats.WindowServer.* /private/tmp/xesnap-stats.*; do [ -f "$f" ] && { echo "$f"; cat "$f"; echo; }; done 2>/dev/null | head -20
echo "== GPU busy (30 samples, 1 s): $(ioreg -r -d 1 -c IOAccelerator 2>/dev/null | grep -c PerformanceStatistics) accel node(s)"
echo "== MANUAL omnibox check: open Chrome, click the omnibox, type a few letters, open and close the suggestion dropdown, move the window over a"
echo "   rounded-clip area. Previously the dropdown/omnibox left stale tiles. PASS = none. If stale tiles reappear:"
echo "   touch /private/tmp/xemtl-self-sample-snapshot   # back to copy snapshot within 1 s, no reboot"
