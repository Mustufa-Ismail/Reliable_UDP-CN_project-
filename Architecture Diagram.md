# Project 15 — Reliable Transport over UDP

## Network topology

The sender, two routers, and receiver run in separate Linux network namespaces on one Ubuntu host. Virtual Ethernet pairs connect the namespaces. Both routers use IP forwarding and static routes.

```mermaid
flowchart TB
    S["Sender · s · 10.0.1.2"]
    R1["Router 1 · r1"]
    R2["Router 2 · r2"]
    D["Receiver · d · 10.0.3.2"]
    T["Traffic shaping"]
    W["Packet capture and analysis"]

    S <-->|"10.0.1.0/24"| R1
    R1 <-->|"10.0.2.0/24 · 10.0.2.1 ↔ 10.0.2.2"| R2
    R2 <-->|"10.0.3.0/24"| D
    T -.->|"Apply test profile"| R1
    T -.->|"Apply test profile"| R2
    S -.->|"Capture on vs0"| W
    D -.->|"Capture on vd0"| W
```

| Node | Namespace | Interface and IPv4 address |
|---|---|---|
| Sender | `s` | `vs0` · `10.0.1.2/24` |
| Router 1 | `r1` | `vr1a` · `10.0.1.1/24`, `vr1b` · `10.0.2.1/24` |
| Router 2 | `r2` | `vr2a` · `10.0.2.2/24`, `vr2b` · `10.0.3.1/24` |
| Receiver | `d` | `vd0` · `10.0.3.2/24` |

The sender uses `10.0.1.1` as its default gateway. The receiver uses `10.0.3.1`. Each router reaches the opposite endpoint subnet through the other router.

## Transfer and measurement

| Component | Role |
|---|---|
| `topology.sh` | Creates the namespaces, links, addresses, and routes. |
| `sender.py` | Sends the 20 MB test file over UDP port `9000` using Selective Repeat, adaptive retransmission timers, flow control, and congestion control. |
| `reciver.py` | ACKs individual packets, buffers out-of-order data, reconstructs the file, and prints its SHA-256 hash. |
| `header.py` | Defines the shared 13-byte packet header. |
| `test.sh` and `tc netem` | Apply delay, loss, reordering, duplication, and rate limiting on the router-to-router link. |
| `iperf3` | Runs the TCP goodput baseline on port `5201` over the same routed path using an equal payload byte count. |
| `tcpdump`, Wireshark, and `udp.lua` | Capture traffic at the sender (`vs0`) and receiver (`vd0`) and decode the custom UDP header. |
| Sender and receiver CSV logs | Record sender timing, congestion window, and retransmissions, plus receiver buffer usage. |

Compare the original and received SHA-256 hashes to verify file integrity. Use the CSV logs and packet captures to inspect protocol behavior during each run.

## Subnets and ports

| Subnet | Network | Connects |
|---|---|---|
| A | `10.0.1.0/24` | Sender and Router 1 |
| B | `10.0.2.0/24` | Router 1 and Router 2 (impaired link) |
| C | `10.0.3.0/24` | Router 2 and Receiver |

| Protocol | Port | Used by |
|---|---|---|
| Reliable UDP (RUDP) | UDP `9000` on the receiver. The sender uses an ephemeral source port. | `sender.py`, `reciver.py` |
| TCP baseline | TCP `5201` on the receiver | `iperf3` |

## Test conditions

On the router-to-router link, `tc netem` applies loss in the data direction and adds half the target round-trip time (RTT) as delay in each direction. The profiles use 1% reordering, 1% duplication, and a 20 Mbit/s rate limit (`rate 20mbit`).

| Condition | Data-direction loss | Target RTT |
|---|---|---|
| C1 | 0% | 20 ms |
| C2 | 1% | 100 ms |
| C3 | 5% | 200 ms |

## Communication flow

RUDP data and control packets travel through both routers. The sender uses an ephemeral UDP port and the receiver listens on UDP `9000`.

```mermaid
sequenceDiagram
    participant S as Sender
    participant R as Receiver
    S->>R: SYN
    R-->>S: SYN-ACK with available receive window
    S->>R: ACK
    loop Selective Repeat until all DATA packets are acknowledged
        S->>R: DATA seq=n, up to 1000 bytes
        alt ACK arrives before timeout
            R-->>S: ACK ack=n with updated receive window
        else Packet timer expires
            S->>R: Retransmit DATA seq=n
        end
    end
    S->>R: FIN
    R-->>S: FIN-ACK after saving the complete file
```

The congestion window (`cwnd`) and advertised receive window (`rwnd`) govern how many packets the sender can send before waiting for ACKs. The receiver acknowledges individual packets and buffers out-of-order data until it can write it in order.

The TCP baseline uses the same routed path. The sender-side `iperf3` client connects to the receiver-side server on TCP port `5201` and sends an equal payload byte count.

The RUDP header is 13 bytes in network byte order (`!BIIHH`).

| Field | Size |
|---|---|
| Flags | 1 byte |
| Sequence number | 4 bytes |
| Acknowledgment number | 4 bytes |
| Receive window | 2 bytes |
| Payload length | 2 bytes |

The flag values are SYN = 1, ACK = 2, FIN = 4, and DATA = 8. SYN-ACK and FIN-ACK combine SYN or FIN with ACK.
