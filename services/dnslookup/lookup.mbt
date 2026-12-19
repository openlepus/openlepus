///|
#derive(Debug)
pub(all) enum LookupResult {
  Answer(rcode~ : Int32, records~ : Array[@dns.LookupRecord])
  Timeout
}

///|
/// One numeric resolver and one A or AAAA question. The single deadline
/// includes UDP, unrelated replies and any TCP retry. No shell is invoked.
pub async fn lookup(
  resolver : String,
  name : String,
  ipv6~ : Bool = false,
) -> LookupResult {
  let target = @socket.Addr::parse(resolver)
  guard target.ip is Ipv4(ip) &&
    ip != 0U &&
    ip != 0xffffffffU &&
    !target.ip.is_multicast() &&
    target.port != 0 else {
    fail("invalid DNS resolver")
  }
  guard @env.rand(2) is Some(random) && random.length() == 2 else {
    fail("DNS transaction entropy unavailable")
  }
  let id = ((random[0].to_int() << 8) | random[1].to_int()).to_uint16()
  guard @dns.Lookup::new(name, id, ipv6~) is Some(question) else {
    fail("invalid DNS name")
  }
  let result = @async.with_timeout_opt(3000, () => exchange(target, question))
  match result {
    None => Timeout
    Some(value) => value
  }
}

///|
async fn exchange(
  target : @socket.Addr,
  question : @dns.Lookup,
) -> LookupResult {
  let udp = @socket.UdpClient(target)
  defer udp.close()
  udp.send(question.packet())
  // An IPv4 UDP payload cannot exceed this buffer; the peer is fixed by the
  // connected socket. Bound unrelated replies as well as the deadline.
  for _ in 0..<64 {
    let packet = udp.recv(max_len=65535)
    match question.receive(packet[:]) {
      Some(Complete(rcode~, answers~)) => return Answer(rcode~, records=answers)
      Some(Truncated) => return tcp_exchange(target, question)
      None => @async.pause()
    }
  }
  fail("too many unrelated DNS responses")
}

///|
async fn tcp_exchange(
  target : @socket.Addr,
  question : @dns.Lookup,
) -> LookupResult {
  let tcp = @socket.Tcp::connect(target)
  defer tcp.close()
  guard @dns.tcp_frame(question.packet()) is Some(request) else {
    fail("invalid DNS request")
  }
  tcp.write(request)
  let header = tcp.read_exactly(2)
  guard @dns.tcp_length(header[0], header[1]) is Some(size) else {
    fail("invalid DNS TCP length")
  }
  let reply = tcp.read_exactly(size)
  match question.receive(reply[:]) {
    Some(Complete(rcode~, answers~)) => Answer(rcode~, records=answers)
    _ => fail("invalid DNS TCP response")
  }
}
