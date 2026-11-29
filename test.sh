#!/bin/bash
# Usage (from the project folder):  sudo ./run_tests.sh
# Quick check with a small file:    sudo FILE=mid.bin RUNS=1 
#				    ./run_tests.sh

FILE=${FILE:-test20mb.bin}
RUNS=${RUNS:-3}
RATE=20mbit
CONDS="C1:0:20 C2:1:100 C3:5:200"        # name:loss%:RTT_ms
OUT=results/results.csv

if [ "$EUID" -ne 0 ]; then echo "run with sudo"; exit 1; fi
[ -f "$FILE" ] || head -c 20M /dev/urandom > "$FILE"

mkdir -p results
bash topology.sh > /dev/null
echo "condition,loss_pct,rtt_ms,proto,run,goodput_mbps,time_s,retx,hash_ok" > $OUT

clear_netem() {
  ip netns exec r1 tc qdisc del dev vr1b root 2>/dev/null
  ip netns exec r2 tc qdisc del dev vr2a root 2>/dev/null
}
trap clear_netem EXIT

set_netem() {   # $1 = loss %, $2 = RTT ms
  local d=$(( $2 / 2 ))ms
  ip netns exec r1 tc qdisc replace dev vr1b root netem delay $d loss $1% reorder 1% 50% duplicate 1% rate $RATE
  ip netns exec r2 tc qdisc replace dev vr2a root netem delay $d rate $RATE
}

for c in $CONDS; do
  IFS=: read name loss rtt <<< "$c"
  set_netem $loss $rtt
  echo "=== $name: loss $loss%, RTT $rtt ms ==="

  for run in $(seq $RUNS); do
    # ---- RUDP ----
    rm -f recv.bin client_log.csv
    ip netns exec d python3 reciver.py 10.0.3.2 9000 recv.bin --log results/${name}_run${run}_receiver.csv > /dev/null &
    RPID=$!
    sleep 1
    line=$(ip netns exec s python3 sender.py 10.0.3.2 9000 $FILE | tail -1)
    wait $RPID
    cmp -s $FILE recv.bin && ok=yes || ok=NO
    mv client_log.csv results/${name}_run${run}_sender.csv 2>/dev/null
    retx=$(echo "$line" | awk '{print $(NF-5)}')
    secs=$(echo "$line" | awk '{print $(NF-3)}')
    mbps=$(echo "$line" | awk '{print $(NF-1)}')
    echo "$name,$loss,$rtt,rudp,$run,$mbps,$secs,$retx,$ok" >> $OUT
    echo "  rudp run $run: $mbps Mbps, $secs s, $retx retx, hash $ok"

       # ---- TCP (iperf3, same amount of data) ----
    ip netns exec d iperf3 -s -1 -D > /dev/null
    sleep 1
    t0=$(date +%s.%N)
    ip netns exec s iperf3 -c 10.0.3.2 -n 20M -J > results/${name}_run${run}_tcp.json
    t1=$(date +%s.%N)
    read mbps secs <<< $(awk -v a=$t0 -v b=$t1 'BEGIN { s = b - a; printf "%.2f %.2f", 20971520 * 8 / s / 1e6, s }')
    echo "$name,$loss,$rtt,tcp,$run,$mbps,$secs,,yes" >> $OUT
    echo "  tcp  run $run: $mbps Mbps, $secs s"
  done
done

echo
python3 - << 'PY'
import csv, statistics as st
rows = list(csv.DictReader(open("results/results.csv")))
print("condition proto  goodput mean ± std (Mbps)   time mean ± std (s)")
for cond in dict.fromkeys(r["condition"] for r in rows):
    for proto in ("rudp", "tcp"):
        g = [float(r["goodput_mbps"]) for r in rows if r["condition"] == cond and r["proto"] == proto]
        t = [float(r["time_s"]) for r in rows if r["condition"] == cond and r["proto"] == proto]
        sd = lambda x: st.stdev(x) if len(x) > 1 else 0.0
        print(f"{cond:9} {proto:5}  {st.mean(g):8.2f} ± {sd(g):<8.2f}      {st.mean(t):8.2f} ± {sd(t):.2f}")
PY

[ -n "$SUDO_USER" ] && chown -R $SUDO_USER:$SUDO_USER results recv.bin "$FILE" 2>/dev/null
echo "saved: results/results.csv"
