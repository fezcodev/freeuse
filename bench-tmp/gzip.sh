#!/bin/bash
. "$(dirname "$0")/lib.sh"; serve 4801 $BASE ',"maxSessions":16'; serve 4802 $GZIP ',"maxSessions":16'; sleep 3; tail -n1 $T/48*.log
V=before=4801,after=4802; P=small-eval,text-4k,text-8k,text-16k,user-tabs-60,tree,long-page,screenshot,big-screenshot; nproc; uname -m; uptime
net() { l=$1; shift; $NODE $B/net.mjs "$l" 10.77.0.2 "$@" $V; }
echo "== no added delay"; inns $NODE $B/net.mjs "same machine" 10.77.0.2 25 $P $V; inns $NODE $B/net.mjs "loopback" 127.0.0.1 25 $P $V; net "no shaping" 25 $P
echo "== links"
link delay 5ms rate 1gbit; net "5 ms 1 Gbit" 21 $P
link delay 20ms rate 200mbit; net "20 ms 200 Mbit" 21 $P
link delay 35ms rate 50mbit; net "35 ms 50 Mbit" 21 $P
link delay 35ms rate 10mbit; net "35 ms 10 Mbit" 15 $P
link delay 80ms rate 2mbit; net "80 ms 2 Mbit" 9 small-eval,text-8k,user-tabs-60,tree,long-page,screenshot
link delay 200ms rate 1mbit loss 1%; net "200 ms 1 Mbit 1% loss" 15 small-eval,user-tabs-60,tree,long-page,screenshot
echo "== pings of a fifth agent while four fetch 8 MB each, no shaping"; nolink; $NODE $B/block.mjs 10.77.0.2 12
echo "== link silent for 5 s in the middle of a result, then the server killed"; export B T; $NODE $B/cutdrive.mjs
serve 4801 $BASE ',"maxSessions":16'; serve 4802 $GZIP ',"maxSessions":16'; sleep 3
n=$((2 * $(nproc))); echo "== busy machine, $n endless loops on $(nproc) cores"; for i in $(seq $n); do $NODE -e 'for(;;);' & busy+=($!); done; sleep 60; uptime
nolink; net "busy, no shaping" 21 $P
link delay 20ms rate 200mbit; net "busy, 20 ms 200 Mbit" 21 $P
link delay 35ms rate 50mbit; net "busy, 35 ms 50 Mbit" 15 $P
link delay 35ms rate 10mbit; net "busy, 35 ms 10 Mbit" 11 $P
nolink; $NODE $B/block.mjs 10.77.0.2 6; kill "${busy[@]}"; kill $(jobs -p); sudo pkill -f freeuse.mjs; exit 0
