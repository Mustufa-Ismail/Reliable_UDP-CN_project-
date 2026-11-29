import socket
import sys
import time
from header import *

host, port, path = sys.argv[1], int(sys.argv[2]), sys.argv[3]
addr = (host, port)

s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)

with open(path, "rb") as f:
    data = f.read()
chunks = [data[i:i + MSS] for i in range(0, len(data), MSS)]
total = len(chunks)


def handshake():
    s.settimeout(1.0)
    for _ in range(10):
        s.sendto(pack(SYN), addr)
        try:
            reply, _ = s.recvfrom(2048)
        except socket.timeout:
            continue
        flags, _, _, window, _ = unpack(reply)
        if flags & SYN and flags & ACK:
            s.sendto(pack(ACK), addr)
            return window
    sys.exit("handshake failed")


rwnd = handshake()
cwnd = 1.0
ssthresh = 64.0
srtt = None
rttvar = None
rto = 1.0
base = 0
next_seq = 0
acked = set()
sent_at = {}
resent = set()
retx = 0

log = open("client_log.csv", "w")
log.write("time,cwnd,ssthresh,rto,srtt,rwnd,retx\n")
start = time.time()

def send(seq):
    s.sendto(pack(DATA, seq, 0, 0, chunks[seq]), addr)
    sent_at[seq] = time.time()

while base < total:
    win = max(1, int(min(cwnd, rwnd)))
    while next_seq < total and next_seq < base + win:
        send(next_seq)
        next_seq += 1

    outstanding = [s for s in range(base, next_seq) if s not in acked]
    wait = min(sent_at[s] + rto for s in outstanding) - time.time()
    s.settimeout(max(wait, 0.001))

    try:
        reply, _ = s.recvfrom(2048)
    except socket.timeout:
        now = time.time()
        for seq in outstanding:
            if now - sent_at[seq] >= rto:
                send(seq)
                resent.add(seq)
                retx += 1
        ssthresh = max(cwnd / 2, 2)
        cwnd = 1.0
        rto = min(rto * 2, 60)
        continue

    flags, _, ack, window, _ = unpack(reply)
    if flags != ACK:
        continue
    rwnd = window
    if ack < base or ack >= next_seq or ack in acked:
        continue
    acked.add(ack)

    if ack not in resent:
        r = time.time() - sent_at[ack]
        if srtt is None:
            srtt = r
            rttvar = r / 2
        else:
            rttvar = 0.75 * rttvar + 0.25 * abs(srtt - r)
            srtt = 0.875 * srtt + 0.125 * r
        rto = max(srtt + 4 * rttvar, 0.2)

    if cwnd < ssthresh:
        cwnd += 1
    else:
        cwnd += 1 / cwnd

    while base in acked:
        acked.remove(base)
        base += 1

    srtt_text = "" if srtt is None else f"{srtt:.2f}"
    log.write(f"{time.time() - start:.2f},{cwnd:.2f},{ssthresh:.2f},{rto:.2f},"
              f"{srtt_text},{rwnd},{retx}\n")

s.settimeout(1.0)
for _ in range(5):
    s.sendto(pack(FIN, total), addr)
    try:
        if unpack(s.recvfrom(2048)[0])[0] & FIN:
            break
    except socket.timeout:
        pass

elapsed = time.time() - start
log.close()
print(f"{len(data)} bytes, {total} packets, {retx} retransmissions, "
      f"{elapsed:.2f} s, {len(data) * 8 / elapsed / 1e6:.2f} Mbps")

