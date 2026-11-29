import struct

HEADER = struct.Struct("!BIIHH")

SYN  = 1
ACK  = 2
FIN  = 4
DATA = 8
MSS = 1000

def pack(flags, seq=0, ack=0, window=0, payload=b""):
    header = HEADER.pack(flags, seq, ack, window, len(payload))
    return header + payload

def unpack(packet):
    flags, seq, ack, window, length = HEADER.unpack(packet[:HEADER.size])
    payload = packet[HEADER.size:HEADER.size + length]
    return flags, seq, ack, window, payload
