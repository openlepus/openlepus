///|
/// One accepted upstream exchange. The quality snapshot is what the LAN
/// server may publish; the offset is what the clock owner may correct.
priv struct Sample {
  quality : @ntp.Quality
  offset_ns : Int64
}

///|
const EXCHANGE_MS : Int32 = 2000

///|
/// RFC 5905 minimum poll interval for a client. The first exchange runs
/// immediately; later polls keep this floor.
const POLL_MS : Int32 = 16000

///|
/// A fresh connected socket per attempt fixes both endpoints. Never share
/// the read task between sources, and never let a late reply from a replaced
/// source set reach the clock owner.
async fn probe(source : String, boot_ms : Int64) -> Sample? {
  let ip = @socket.IpAddr(source) catch { _ => return None }
  let target = @socket.Addr(ip, 123)
  let socket = @socket.UdpClient(target)
  defer socket.close()
  let sent_ns = @linux.Realtime.nanoseconds()
  guard @ntp.Timestamp::from_unix_nanoseconds(sent_ns) is Some(sent) else {
    return None
  }
  let asked = @ntp.request(sent)
  socket.send(asked.encode())
  let bytes = match
    @async.with_timeout_opt(EXCHANGE_MS, () => socket.recv(max_len=68)) {
    Some(value) => value
    None => return None
  }
  let received_ns = @linux.Realtime.nanoseconds()
  guard @ntp.Timestamp::from_unix_nanoseconds(received_ns) is Some(received) else {
    return None
  }
  guard @ntp.parse(bytes) is Some(reply) && reply.answers(asked) else {
    return None
  }
  guard @ntp.measure(sent, reply.receive, reply.transmit, received)
    is Some(measurement) else {
    return None
  }
  let address = match target.ip {
    Ipv4(value) => value
    _ => return None
  }
  guard @ntp.Quality::from_upstream(reply, measurement, address, boot_ms)
    is Some(quality) else {
    return None
  }
  Some({ quality, offset_ns: measurement.offset_ns, })
}

///|
/// Prefer the shortest round trip among the sources that answered in this
/// pass. A silent source is not evidence against the others.
fn better(candidate : Sample?, best : Sample?) -> Sample? {
  match (candidate, best) {
    (Some(next), Some(previous)) =>
      if next.quality.root_delay < previous.quality.root_delay {
        Some(next)
      } else {
        Some(previous)
      }
    (Some(next), None) => Some(next)
    (None, previous) => previous
  }
}

///|
/// No runtime step is allowed until the pinned Async timers are qualified.
/// Only an already small residual authorizes LAN service. Slewing is not
/// evidence of convergence: the next exchange measures the remaining error.
fn adjust(sample : Sample, write : (Int64) -> Unit raise) -> Bool raise {
  let offset = sample.offset_ns
  let (slew, eligible) = correction(offset)
  if slew {
    write(offset / 1000L)
  }
  eligible
}

///|
fn correction(offset_ns : Int64) -> (Bool, Bool) {
  let residual = offset_ns.abs()
  (residual <= 128000000L, residual <= 1000000L)
}
