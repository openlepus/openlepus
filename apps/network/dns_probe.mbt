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
/// A channel belongs to one foreground child. Only a verified local answer
/// arms it. Require a stopped child or a growing receive queue on the
/// same listener. A running or sleeping process alone proves neither.
priv enum DnsWatch {
  Starting
  Armed
  Paused(UInt64, Int64, Int32)
  Queued(UInt64, UInt64, UInt32, Int64, Int32)
}

///|
fn probe_process(stat : String, pid : Int32) -> (UInt64, Bool)? {
  guard stat.has_prefix("\{pid} (") &&
    stat.rev_split_once(") ") is Some((_, tail)) else {
    return None
  }
  let fields = tail.split(" ").to_array()
  guard fields.length() >= 20 && fields[0] is ("T" | "R" | "S") else {
    return None
  }
  Some((@string.parse_uint64(fields[19], radix=10), fields[0] == "T")) catch {
    _ => None
  }
}

///|
fn DnsWatch::miss(
  self : DnsWatch,
  started : UInt64,
  now_ms : Int64,
) -> DnsWatch {
  match self {
    Starting => Starting
    Paused(previous, last, count) if previous == started &&
      now_ms - last >= 2000L &&
      now_ms - last <= 32000L => Paused(started, now_ms, count + 1)
    _ => Paused(started, now_ms, 1)
  }
}

///|
fn DnsWatch::backlog(
  self : DnsWatch,
  started : UInt64,
  queue : (UInt64, UInt32)?,
  now : Int64,
) -> DnsWatch {
  guard !(self is Starting) else { return Starting }
  guard queue is Some((inode, bytes)) && bytes > 0U else { return Armed }
  match self {
    Queued(previous, socket, size, last, count) if previous == started &&
      inode == socket &&
      bytes > size &&
      now - last >= 2000L &&
      now - last <= 32000L => Queued(started, inode, bytes, now, count + 1)
    _ => Queued(started, inode, bytes, now, 1)
  }
}

///|
/// A late observer cannot corroborate a stalled worker. Clock failures
/// propagate to the listener owner as unknown evidence.
fn dns_timeout_sample(start_ms : Int64, now_ms : Int64) -> Int64? {
  let elapsed = now_ms - start_ms
  if elapsed >= 500L && elapsed <= 1000L {
    Some(now_ms)
  } else {
    None
  }
}

///|
/// Both the UDP reply and the later process observation can outlive a
/// reload or stop. Recheck the pinned child after each asynchronous read.
fn Listeners::accepts_dns_probe(
  self : Listeners,
  channel : DnsChannel,
  generation : UInt64,
  pid : Int32?,
  cancelled~ : Bool,
) -> Bool raise {
  !cancelled &&
  !self.writing &&
  channel.generation == generation &&
  self.current(channel) &&
  channel.owner.matches(pid)
}

///|
fn Listeners::needs_readback(
  self : Listeners,
  channel : DnsChannel,
  pid : Int32,
) -> Bool {
  guard channel.owner is Supervised(owner, source, _) else { return false }
  owner != pid ||
  (source == FromLease && channel.installed != Some(self.desired))
}

///|
async fn Listeners::dns_status(
  self : Listeners,
  address : String,
) -> (@model.Condition, @model.Condition) {
  let daemon = self.worker(Dns)
  let before = daemon.pid()
  if !self.writing &&
    self.channel is Some(old) &&
    before is Some(actual) &&
    self.needs_readback(old, actual) &&
    @roles.supervised_lan() is Some(fd) {
    @async.with_timeout(250, () => self.select_dns(fd, Refresh(old)))
  }
  let active = self.channel
  let (watch, generation) = match active {
    Some(channel) => {
      let previous = channel.watch
      channel.watch = if previous is Starting { Starting } else { Armed }
      (previous, channel.generation)
    }
    None => (Starting, 0UL)
  }
  let target = @socket.Addr(@socket.IpAddr(address[:]), 53)
  let start = @monotonic.now_ms()
  let result = @async.with_timeout_opt(500, () => {
    query_dns(target, daemon.dns_marker())
  })
  guard before == daemon.pid() else { return (Unknown, Unknown) }
  if daemon is Dnsd(Lan) &&
    active is Some(channel) &&
    self.accepts_dns_probe(
      channel,
      generation,
      before,
      cancelled=@async.is_being_cancelled(),
    ) {
    if result is Some(Ready) {
      channel.watch = Armed
    } else if result is None && !(watch is Starting) {
      let pid = channel.owner.pid()
      let stat = @fs.read_text("/proc/\{pid}/stat")
      guard probe_process(stat, pid) is Some((started, stopped)) else {
        return (TimedOut, Ready)
      }
      let queue = if stopped {
        None
      } else {
        @listeners.udp_backlog(address, 53)
      }
      if dns_timeout_sample(start, @monotonic.now_ms()) is Some(now) &&
        self.accepts_dns_probe(
          channel,
          generation,
          before,
          cancelled=@async.is_being_cancelled(),
        ) {
        channel.watch = if stopped {
          watch.miss(started, now)
        } else {
          watch.backlog(started, queue, now)
        }
        if channel.watch is (Paused(_, _, 3) | Queued(_, _, _, _, 3)) {
          match channel.owner {
            Child(_) => self.retire(Dns)
            Supervised(pid, _, token) => {
              guard @roles.supervised_lan() is Some(fd) &&
                @roles.NativeMessage::StalledDns(token, pid).send(fd) else {
                return (TimedOut, Ready)
              }
            }
          }
          return (Drifted, Drifted)
        }
      }
    }
  }
  if active is Some(channel) &&
    before is Some(pid) &&
    channel.owner is Supervised(_, FromLease, _) &&
    (
      self.writing ||
      !self.current(channel) ||
      self.needs_readback(channel, pid)
    ) {
    return (Unknown, Ready)
  }
  let dns : @model.Condition = match (before, result) {
    (Some(_), Some(Ready)) => Ready
    (None, Some(Drifted)) => Drifted
    (_, None) => TimedOut
    _ => Unknown
  }
  (dns, if before is Some(_) { Ready } else { Drifted })
}
