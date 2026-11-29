-- Reliable Transport over UDP, matching header.py's !BIIHH layout.
local protocol = Proto("reliable_udp", "Reliable Transport over UDP")
local header_size = 13

local flag_names = {
    [0x01] = "SYN",
    [0x02] = "ACK",
    [0x03] = "SYN-ACK",
    [0x04] = "FIN",
    [0x06] = "FIN-ACK",
    [0x08] = "DATA"
}

local flags = ProtoField.uint8("reliable_udp.flags", "Flags", base.HEX, flag_names)
local syn = ProtoField.bool("reliable_udp.syn", "SYN", 8, nil, 0x01)
local ack = ProtoField.bool("reliable_udp.ack", "ACK", 8, nil, 0x02)
local fin = ProtoField.bool("reliable_udp.fin", "FIN", 8, nil, 0x04)
local data = ProtoField.bool("reliable_udp.data", "DATA", 8, nil, 0x08)
local seq = ProtoField.uint32("reliable_udp.seq", "Sequence number", base.DEC)
local ack_num = ProtoField.uint32("reliable_udp.ack_num", "Acknowledgment number", base.DEC)
local window = ProtoField.uint16("reliable_udp.window", "Receive window (packets)", base.DEC)
local length = ProtoField.uint16("reliable_udp.length", "Payload length (bytes)", base.DEC)
local payload = ProtoField.bytes("reliable_udp.payload", "Payload")
protocol.fields = {flags, syn, ack, fin, data, seq, ack_num, window, length, payload}

local invalid_length = ProtoExpert.new(
    "reliable_udp.invalid_length", "Invalid or truncated packet length",
    expert.group.MALFORMED, expert.severity.ERROR
)
protocol.experts = {invalid_length}

function protocol.dissector(buffer, pinfo, tree)
    local captured = buffer:len()
    local subtree = tree:add(protocol, buffer())
    pinfo.cols.protocol = "Reliable UDP"

    if captured < header_size then
        subtree:add_proto_expert_info(invalid_length, "Incomplete 13-byte header")
        pinfo.cols.info = "Incomplete header"
        return
    end

    local flag_bytes = buffer(0, 1)
    local flag_tree = subtree:add(flags, flag_bytes)
    flag_tree:add(syn, flag_bytes)
    flag_tree:add(ack, flag_bytes)
    flag_tree:add(fin, flag_bytes)
    flag_tree:add(data, flag_bytes)

    -- TreeItem:add reads these integer ranges in network byte order.
    subtree:add(seq, buffer(1, 4))
    subtree:add(ack_num, buffer(5, 4))
    subtree:add(window, buffer(9, 2))
    subtree:add(length, buffer(11, 2))

    local declared = buffer(11, 2):uint()
    local available = captured - header_size
    local payload_size = math.min(declared, available)
    if payload_size > 0 then
        subtree:add(payload, buffer(header_size, payload_size))
    end

    local summary = string.format("%s Seq=%u Ack=%u Win=%u Len=%u",
        flag_names[flag_bytes:uint()] or "Unknown flags",
        buffer(1, 4):uint(), buffer(5, 4):uint(), buffer(9, 2):uint(), declared)
    if declared ~= available then
        subtree:add_proto_expert_info(invalid_length, string.format(
            "Header declares %u payload bytes, capture contains %u", declared, available
        ))
        summary = summary .. " [Length mismatch]"
    end
    pinfo.cols.info = summary
end

DissectorTable.get("udp.port"):add(9000, protocol)

