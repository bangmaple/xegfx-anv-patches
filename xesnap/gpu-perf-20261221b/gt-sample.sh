#!/bin/bash
# PASSIVE sampler (reads only, no load): GT act/req, device utilization, WindowServer CPU, once a second.
#   bash gt-sample.sh [seconds=60] > file ; summary printed to stderr. Safe sysctls only (debug.xegfx_gt, ioreg, ps).
N=${1:-60}; WS=$(pgrep -x WindowServer | head -1)
for i in $(seq 1 "$N"); do
  g=$(sysctl -n debug.xegfx_gt | grep -oE "act [0-9]+ req [0-9]+" | awk '{print $2}')
  u=$(ioreg -r -c IOAccelerator -d1 2>/dev/null | grep -oE '"Device Utilization %"=[0-9]+' | head -1 | cut -d= -f2)
  w=$(ps -o pcpu= -p "$WS" | tr -d ' ')
  echo "$(date +%T) act=$g util=${u:-0} ws=${w:-0}"; sleep 1
done | tee >(awk '{split($2,a,"=");split($3,b,"=");split($4,c,"="); n++; s+=a[2]; u+=b[2]; w+=c[2]; if(a[2]<=550)lo++} END{printf "SUMMARY n=%d act_mean=%.0f MHz act<=550:%d util_mean=%.1f%% ws_cpu_mean=%.1f%%\n",n,s/n,lo,u/n,w/n}' >&2)
