# Project 15: Reliable Transport over UDP

Selective Repeat with flow control and congestion control, built in Python on top of UDP and compared with TCP over a routed two-router topology.

**Team:** Mustufa Ismail (24K-0742), Haseem Samoo (24K-0666)
**Course:** Computer Networks

## What it does

RUDP is a reliable transport protocol implemented in user space over UDP. It provides:

- SYN / SYN-ACK / ACK connection setup and FIN / FIN-ACK teardown
- Selective Repeat with a timer per packet and individual ACKs
- Adaptive retransmission timeout (RFC 6298: SRTT, RTTVAR, Karn's rule, exponential backoff)
- Flow control with a receiver-advertised window
- Congestion control with slow start and AIMD
- A file-transfer application on top

The protocol is tested through two Linux routers where `tc netem` adds delay, loss, reordering and duplication, and is compared with TCP (iperf3) on the same file.

## Files

| File | Purpose |
|---|---|
| `header.py` | 13-byte packet header (`!BIIHH`: flags, seq, ack, window, length), `pack` / `unpack` |
| `sender.py` | RUDP sender: handshake, Selective Repeat, RTO, flow control, slow start + AIMD, logging |
| `reciver.py` | RUDP receiver: ACKs each packet, buffers out-of-order packets, advertises its window, logging |
| `topology.sh` | Builds the routed topology with Linux network namespaces |
| `test.sh` | Runs the full experiment matrix for RUDP and TCP and writes `results/` |
| `udp.lua` | Wireshark dissector for the RUDP header |
| `results/` | Measured data: `results.csv`, per-run sender and receiver logs, TCP JSON |
| `*.pcapng` | Packet captures: `clean.pcapng`, `loss_sender.pcapng`, `loss_receiver.pcapng` |

## Environment

- Ubuntu 24.04 LTS (tested in a VirtualBox VM: 3 CPUs, 6 GB RAM, 25 GB disk)
- Python 3.12
- Packages: iproute2, iperf3, traceroute, tcpdump, wireshark

```bash
sudo apt update
sudo apt install -y iproute2 iperf3 traceroute tcpdump wireshark python3 git
sudo modprobe sch_netem
```

Network namespaces and `tc netem` need Linux and root. WSL2 is not recommended because its default kernel may lack `sch_netem`.

## Topology

```
Sender -- 10.0.1.0/24 -- Router 1 -- 10.0.2.0/24 -- Router 2 -- 10.0.3.0/24 -- Receiver
10.0.1.2     10.0.1.1 | 10.0.2.1       10.0.2.2 | 10.0.3.1        10.0.3.2
                       (netem on this link)
```

| Node | Namespace | Addresses |
|---|---|---|
| Sender | `s` | 10.0.1.2 |
| Router 1 | `r1` | 10.0.1.1, 10.0.2.1 |
| Router 2 | `r2` | 10.0.2.2, 10.0.3.1 |
| Receiver | `d` | 10.0.3.2 |

Ports: RUDP on UDP 9000, TCP baseline (iperf3) on TCP 5201. Routing is static. netem is applied on `vr1b` (router 1, data direction, loss) and `vr2a` (router 2, return direction).

Build the topology (it is lost on reboot, so run it at the start of every session):

```bash
sudo bash topology.sh
sudo ip netns exec s ping -c 3 10.0.3.2
sudo ip netns exec s traceroute -n 10.0.3.2     # expect 10.0.1.1, 10.0.2.2, 10.0.3.2
sudo ip -n r1 route
sudo ip -n r2 route
```

## Quick start: one transfer

```bash
head -c 200K /dev/urandom > small.bin
```

Terminal 1 (receiver):

```bash
sudo ip netns exec d python3 reciver.py 10.0.3.2 9000 recv.bin
```

Terminal 2 (sender):

```bash
sudo ip netns exec s python3 sender.py 10.0.3.2 9000 small.bin
sha256sum small.bin
sudo sha256sum recv.bin       # must be identical
```

Expected with no impairments: 0 retransmissions and matching hashes.

### With loss and delay

```bash
sudo ip netns exec r1 tc qdisc replace dev vr1b root netem delay 50ms loss 5% reorder 1% 50% duplicate 1%
sudo ip netns exec r2 tc qdisc replace dev vr2a root netem delay 50ms
```

Run the receiver and sender again. Expect retransmissions above 0 and matching hashes. Remove netem afterwards:

```bash
sudo ip netns exec r1 tc qdisc del dev vr1b root
sudo ip netns exec r2 tc qdisc del dev vr2a root
```

Receiver options: `reciver.py <host> <port> <output> [--window N] [--log FILE]`. The default window is 64 packets.

## Repeating the experiments

`test.sh` runs 3 conditions x 3 runs x 2 protocols (RUDP and TCP) on a 20 MB file, with 1% reordering, 1% duplication and a 20 Mbps rate limit.

| Condition | Loss | RTT |
|---|---|---|
| C1 | 0% | 20 ms |
| C2 | 1% | 100 ms |
| C3 | 5% | 200 ms |

```bash
sudo -v
nohup sudo bash test.sh > matrix.log 2>&1 &
tail -f matrix.log
```

- It takes about 2 hours (C3 is the slow part). Keep the VM awake and idle while it runs.
- A quick check with a small file and 1 run per condition: `sudo FILE=mid.bin RUNS=1 bash test.sh`
  (create `mid.bin` with `head -c 2M /dev/urandom > mid.bin`). Note that the TCP side still sends 20 MB.
- Output: `results/results.csv` (one row per run), plus `results/<cond>_run<N>_sender.csv`, `_receiver.csv` and `_tcp.json`.
- The script prints a summary table (mean and standard deviation) at the end.

**How goodput is measured:** for both protocols, goodput is the file size divided by the transfer time. RUDP is timed inside the sender. TCP is timed with a stopwatch around the iperf3 client, and goodput is 20 MiB x 8 / time. iperf3's own received-bytes report is not used because it was unreliable in our first run.

## Results (3 runs each, mean ± standard deviation)

| Condition | RUDP goodput (Mbps) | TCP goodput (Mbps) |
|---|---|---|
| C1: 0% loss, 20 ms | 17.89 ± 0.11 | 18.32 ± 0.27 |
| C2: 1% loss, 100 ms | 0.81 ± 0.03 | 1.91 ± 0.75 |
| C3: 5% loss, 200 ms | 0.17 ± 0.03 | 0.31 ± 0.04 |

Every RUDP run delivered the file intact (matching SHA-256). Without loss, RUDP reaches about 98% of TCP. Under loss TCP is about twice as fast: RUDP detects loss only by timeout and each timeout resets the congestion window to 1. Fast retransmit is the natural extension.

## Packet captures

Install the dissector and open a capture:

```bash
mkdir -p ~/.local/lib/wireshark/plugins
cp udp.lua ~/.local/lib/wireshark/plugins/
wireshark clean.pcapng &
```

The Protocol column should read "Reliable UDP". Useful filters: `reliable_udp.syn` (handshake), `reliable_udp.fin` (teardown), `reliable_udp.data`. A repeated `Seq` in `loss_sender.pcapng` is a retransmission.

To record your own capture (sender side, run in a separate terminal before the transfer):

```bash
sudo ip netns exec s tcpdump -i vs0 -U -w mycapture.pcapng udp port 9000
```

## Logs

- `client_log.csv` (sender): time, cwnd, ssthresh, rto, srtt, rwnd, retx
- receiver log: time, event, seq, next_seq, buffered_packets, rwnd

## Known limitations

- Loss is detected only by timeout (no fast retransmit, no SACK), so goodput under loss is lower than TCP.
- Netem loss is applied only to the data direction, for both RUDP and TCP.
- Results come from 3 runs per condition inside one VM, so standard deviations are rough.

## AI-use disclosure

AI assistance was used to understand technical concepts, draft and edit the project proposal, and prepare this technical report and its diagrams using project materials. It was also used to assist with virtual machine and Linux environment setup, as well as debugging the project code and scripts. 
