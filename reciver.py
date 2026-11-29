import argparse
import csv
import hashlib
import os
import socket
import tempfile
import time
from pathlib import Path

from header import ACK, DATA, FIN, HEADER, MSS, SYN, pack, unpack


def receive(sock, output, log, capacity):
    peer = None
    next_seq = 0
    pending = {}
    digest = hashlib.sha256()
    received_bytes = 0
    start = time.monotonic()
    deadline = None
    log.writerow(("time", "event", "seq", "next_seq", "buffered_packets", "rwnd"))

    # Publish the destination only after all packets have arrived.
    with tempfile.NamedTemporaryFile(dir=output.parent, delete=False) as stream:
        temporary_path = Path(stream.name)
        try:
            while True:
                if deadline is not None:
                    remaining = deadline - time.monotonic()
                    if remaining <= 0:
                        break
                    sock.settimeout(remaining)

                try:
                    packet, address = sock.recvfrom(65535)
                except socket.timeout:
                    break

                if len(packet) < HEADER.size:
                    continue
                declared_length = HEADER.unpack_from(packet)[4]
                if len(packet) != HEADER.size + declared_length:
                    continue

                flags, seq, _, _, payload = unpack(packet)
                if peer is None:
                    if flags != SYN or payload:
                        continue
                    peer = address
                if address != peer:
                    continue

                if deadline is not None:
                    if flags == FIN and seq == next_seq and not payload:
                        sock.sendto(pack(FIN | ACK, ack=seq), peer)
                    continue

                if flags == SYN and not payload:
                    sock.sendto(pack(SYN | ACK, window=capacity - len(pending)), peer)
                elif flags == DATA and 0 < len(payload) <= MSS:
                    if seq >= next_seq + capacity:
                        continue
                    if seq >= next_seq:
                        pending.setdefault(seq, payload)

                    while next_seq in pending:
                        chunk = pending.pop(next_seq)
                        stream.write(chunk)
                        digest.update(chunk)
                        received_bytes += len(chunk)
                        next_seq += 1

                    available = capacity - len(pending)
                    sock.sendto(pack(ACK, ack=seq, window=available), peer)
                    log.writerow((
                        f"{time.monotonic() - start:.6f}", "data", seq,
                        next_seq, len(pending), available,
                    ))
                elif flags == FIN and not payload and seq == next_seq and not pending:
                    # Accept DATA and FIN from the SYN peer even if its final
                    # handshake ACK was lost or reordered.
                    stream.close()
                    os.replace(temporary_path, output)
                    sock.sendto(pack(FIN | ACK, ack=seq), peer)
                    print(f"Received {received_bytes} bytes in {next_seq} packets", flush=True)
                    print(f"SHA-256: {digest.hexdigest()}", flush=True)
                    # Allow the sender's five one-second FIN attempts.
                    deadline = time.monotonic() + 5.5
        finally:
            temporary_path.unlink(missing_ok=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("host", help="Local IPv4 address to bind")
    parser.add_argument("port", type=int)
    parser.add_argument("output", type=Path)
    parser.add_argument("--window", type=int, default=64, help="Receive window in packets")
    parser.add_argument("--log", type=Path, default=Path("receiver_log.csv"))
    args = parser.parse_args()

    if not 1 <= args.window <= 65535:
        parser.error("--window must be between 1 and 65535 packets")
    if args.output.resolve() == args.log.resolve():
        parser.error("the output and CSV log must use different paths")

    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.bind((args.host, args.port))
        with args.log.open("w", newline="") as log_file:
            print(f"Listening on {args.host}:{args.port}", flush=True)
            receive(sock, args.output, csv.writer(log_file), args.window)


if __name__ == "__main__":
    main()
