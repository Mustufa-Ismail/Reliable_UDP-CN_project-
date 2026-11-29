#!/bin/bash

for n in s r1 r2 d; do
  ip netns del $n 2>/dev/null
  ip netns add $n
done

ip link add vs0 type veth peer name vr1a
ip link set vs0 netns s
ip link set vr1a netns r1

ip link add vr1b type veth peer name vr2a
ip link set vr1b netns r1
ip link set vr2a netns r2

ip link add vr2b type veth peer name vd0
ip link set vr2b netns r2
ip link set vd0 netns d

ip -n s  addr add 10.0.1.2/24 dev vs0
ip -n r1 addr add 10.0.1.1/24 dev vr1a
ip -n r1 addr add 10.0.2.1/24 dev vr1b
ip -n r2 addr add 10.0.2.2/24 dev vr2a
ip -n r2 addr add 10.0.3.1/24 dev vr2b
ip -n d  addr add 10.0.3.2/24 dev vd0

for n in s r1 r2 d;
 do ip -n $n link set lo up;
 done
ip -n s  link set vs0 up
ip -n r1 link set vr1a up
ip -n r1 link set vr1b up
ip -n r2 link set vr2a up
ip -n r2 link set vr2b up
ip -n d  link set vd0 up

ip netns exec r1 sysctl -qw net.ipv4.ip_forward=1
ip netns exec r2 sysctl -qw net.ipv4.ip_forward=1

ip -n s  route add default via 10.0.1.1
ip -n d  route add default via 10.0.3.1
ip -n r1 route add 10.0.3.0/24 via 10.0.2.2
ip -n r2 route add 10.0.1.0/24 via 10.0.2.1

echo "topology ready"
