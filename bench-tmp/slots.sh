#!/bin/bash
. "$(dirname "$0")/lib.sh"; serve 4811 $BASE; serve 4812 $SLOTS; serve 4814 $SLOTS ',"maxSessions":4'; serve 4813 $BASE ',"maxSessions":32'; sleep 3; tail -n1 $T/48*.log; nproc; uptime
link delay 35ms rate 50mbit; s() { $NODE $B/slots.mjs 10.77.0.2 "$@"; }
echo "== agents taking turns, 35 ms"; s turns 8 4811=before 4812=after
echo "== 4 agents at work while others only connect"; for i in 1 2 3; do for p in 100 3000; do echo "calls $p ms after each newcomer"; PAUSE=$p s starters 6 4811=before 4812=after 4814="after, maxSessions 4"; done; done
echo "== more agents than slots, all at once"; for i in 1 2 3 4 5; do s crowd 10 4811="before, 4 slots" 4814="after, 4 slots" 4813="before, 32 slots" 4812="after, 32 slots"; done
nolink; sudo pkill -f freeuse.mjs
true
kill $(jobs -p); exit 0
