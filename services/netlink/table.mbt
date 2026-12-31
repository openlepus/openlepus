///|
/// NFNL_SUBSYS_NFTABLES, NFT_MSG_GETTABLE. Request one IPv4 table, never a
/// dump. A fresh socket has exactly one outstanding sequence.
fn table_request(name : String, sequence : UInt32) -> @wire.Message raise {
  let attr : @wire.Attribute = {
    raw_kind: 1,
    payload: @wire.string_payload(name),
  }
  guard !name.is_empty() &&
    !name.contains("\u0000") &&
    attr.payload.length() <= 256 else {
    fail("invalid table name")
  }
  {
    header: { kind: 0x0a01, flags: 1, sequence, port: 0U, },
    payload: b"\x02\x00\x00\x00" + @wire.encode_attributes([attr]),
  }
}

///|
/// Only an ENOENT carrying the complete original request establishes
/// absence. An ambiguous result must never trigger a policy rewrite.
fn table_present(request : @wire.Message, packet : Bytes) -> Bool raise {
  guard @wire.decode(packet) is [reply] &&
    reply.header.sequence == request.header.sequence &&
    reply.header.flags == 0 else {
    fail("unexpected table response")
  }
  if reply.header.kind == 2 {
    guard @wire.i32(reply.payload, 0) == -2 &&
      reply.payload[4:] == @wire.encode(request) else {
      fail("table query failed")
    }
    return false
  }
  // NEWTABLE carries the current generation in the last two nfgenmsg bytes.
  guard reply.header.kind == 0x0a00 && reply.payload is [2, 0, _, _, .. attrs] else {
    fail("unexpected table family or message")
  }
  let names = @wire.decode_attributes(attrs.to_owned()).filter(a => {
    a.kind() == 1
  })
  guard names is [name] &&
    @wire.encode_attributes([name]) == request.payload[4:].to_owned() else {
    fail("unmatched table name")
  }
  true
}

///|
/// Presence alone does not establish the contents of a table.
pub async fn ipv4_table_present(name : String) -> Bool {
  let request = table_request(name, 1U)
  let bytes = @wire.encode(request)
  let fd = open_socket(protocol=12) // NETLINK_NETFILTER
  guard fd >= 0 else { fail("netfilter socket unavailable") }
  defer ignore(@linux.close_fd(fd))
  guard send(fd, bytes, bytes.length()) == 0 else {
    fail("table query send failed")
  }
  let buffer = FixedArray::make(4096, b'\x00')
  let meta : FixedArray[Int32] = [0, 0]
  let deadline = @linux.BootTime.milliseconds() + 2000L
  for ;; {
    guard @linux.BootTime.milliseconds() < deadline else {
      fail("table query timeout")
    }
    let n = receive(fd, buffer, buffer.length(), meta)
    if n == -11 {
      @async.sleep(5)
      continue
    }
    guard n > 0 && meta[0] == 1 && meta[1] == 0 else {
      fail("invalid table datagram")
    }
    return table_present(request, Bytes::from_array(buffer[:n]))
  }
}
