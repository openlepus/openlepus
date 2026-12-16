///|
/// One nonrecursive question, ready.openlepus.test IN TXT. There is no
/// resolver, search domain, or fallback to a different destination.
let dns_question : Bytes = b"\x05ready\x09openlepus\x04test\x00\x00\x10\x00\x01"

///|
fn dns_request(id : UInt16) -> Bytes {
  let prefix = Bytes::from_array([(id >> 8).to_byte(), id.to_byte()])
  prefix + b"\x00\x00\x00\x01\x00\x00\x00\x00\x00\x00" + dns_question
}

///|
/// Accept only the single TXT answer from the configured local record.
/// dnsmasq can compress the answer name with a pointer to the question.
/// Never follow an arbitrary offset or trust a length from the packet.
fn dns_answer(packet : Bytes, request : Bytes, marker : String) -> Bool {
  guard packet.length() >= request.length() &&
    packet[:2] == request[:2] &&
    packet[2:12] is [0x80 | 0x84, 0 | 0x80, 0, 1, 0, 1, 0, 0, 0, 0] &&
    packet[12:request.length()] == request[12:] else {
    return false
  }
  let answer = packet[request.length():]
  let name = dns_question[:dns_question.length() - 4]
  let record = if answer.has_prefix(b"\xc0\x0c") {
    answer[2:]
  } else if answer.has_prefix(name) {
    answer[name.length():]
  } else {
    return false
  }
  record is [0, 16, 0, 1, _, _, _, _, 0, size, len, .. data] &&
  size.to_int() == data.length() + 1 &&
  len.to_int() == data.length() &&
  data.equal_to_bytes(@utf8.encode(marker))
}

///|
/// Connected UDP filters by source address and port. A missing local
/// address must not let a probe leave via the default route.
async fn query_dns(target : @socket.Addr, marker : String) -> @model.Condition {
  let client = @socket.UdpClient(target)
  defer client.close()
  guard client.local_addr().ip == target.ip else { return Unknown }
  let request = dns_request(@async.now().to_uint16())
  client.send(request)
  let packet = client.recv(max_len=513) catch {
    @os_error.OsError(ConnectionRefused, ..) => return Drifted
    err => raise err
  }
  if dns_answer(packet, request, marker) {
    Ready
  } else {
    Unknown
  }
}

///|
/// Only an absent daemon AND a local port refusal allow a new instance.
/// A process which did not respond stays untouched, as does any ambiguous
/// identity. Recheck ownership after the transaction, including readback.
async fn Daemon::dns_status(
  self : Daemon,
  address : String,
) -> (@model.Condition, @model.Condition) {
  let before = self.pid()
  let target = @socket.Addr(@socket.IpAddr(address[:]), 53)
  let result = @async.with_timeout_opt(500, () => {
    query_dns(target, self.dns_marker())
  })
  guard before == self.pid() else { return (Unknown, Unknown) }
  let dns : @model.Condition = match (before, result) {
    (Some(_), Some(Ready)) => Ready
    (None, Some(Drifted)) => Drifted
    (_, None) => TimedOut
    _ => Unknown
  }
  (dns, if before is Some(_) { Ready } else { Drifted })
}
