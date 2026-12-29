///|
extern "C" fn upstream_address() -> UInt32 = "upstream_address"

///|
#borrow(data)
extern "C" fn upstream_open(ip : UInt32, data : Bytes, n : Int32) -> Int32 = "upstream_open"

///|
#borrow(data)
extern "C" fn upstream_read(fd : Int32, data : FixedArray[Byte]) -> Int32 = "upstream_read"

///|
extern "C" fn upstream_close(fd : Int32) -> Unit = "upstream_close"

///|
priv struct Flight {
  fd : Int32
  client : UInt32
  port : Int32
  attempt : @dns.Attempt
}

///|
let upstream : @dns.Forwarder = @dns.Forwarder::new(None, 4, 4, 1800L).unwrap()

///|
let flights : Array[Flight] = []

///|
let resolver : Ref[UInt32] = Ref(0U)

///|
let last_station : Ref[UInt32] = Ref(0U)

///|
let refresh : Ref[Int64] = Ref(0L)

///|
fn respond_dns(src : UInt32, port : Int32, step : @dns.Step, t : Int64) -> Unit {
  match step {
    Reply(reply) => {
      answers.val += 1
      wifi_write(53, src, port, reply, reply.length())
    }
    Send(a) => {
      // A truncated upstream reply can request TCP fallback, which this
      // UDP-only adapter declines via the model's normal failure path.
      let fd = if a.tcp {
        -1
      } else {
        upstream_open(resolver.val, a.payload, a.payload.length())
      }
      if fd < 0 {
        respond_dns(src, port, upstream.unavailable(a, t), t)
      } else {
        flights.push({ fd, client: src, port, attempt: a, })
      }
    }
    Ignore => ()
  }
}

///|
fn answer_query(src : UInt32, port : Int32, body : BytesView) -> Unit {
  guard src >= pool.first && src <= pool.last else { return }
  let t = now()
  match
    upstream.dispatch(@dns.parse(body), records[:], tcp=false, recursive=true) {
    Drop => ()
    Ready(pending) =>
      if pending.for_write(records[:]) is Some(reply) {
        respond_dns(src, port, Reply(reply), t)
      }
    Forward(query) =>
      respond_dns(
        src,
        port,
        upstream.begin(
          query,
          false,
          (jitter() & 65535U).reinterpret_as_int(),
          t,
        ),
        t,
      )
  }
}

///|
fn poll_resolver() -> Unit {
  let t = now()
  if t >= refresh.val || last_station.val != active_ip.val {
    refresh.val = t + 250L
    let ip = if active_ip.val == 0U { 0U } else { upstream_address() }
    if resolver.val != ip || last_station.val != active_ip.val {
      for f in flights {
        upstream_close(f.fd)
      }
      flights.clear()
      resolver.val = ip
      last_station.val = active_ip.val
      upstream.replace(if ip == 0U { None } else { Some(ip.to_string()) })
    }
  }
  for i = flights.length() - 1; i >= 0; i = i - 1 {
    let f = flights[i]
    let step = if t >= f.attempt.deadline_ms {
      upstream.timeout(f.attempt, t)
    } else {
      let n = upstream_read(f.fd, buf)
      guard n > 0 else { continue }
      upstream.receive(f.attempt, Bytes::makei(n, i => buf[i])[:], t)
    }
    if step is Ignore && upstream.current(f.attempt) {
      continue
    }
    upstream_close(f.fd)
    ignore(flights.remove(i))
    respond_dns(f.client, f.port, step, t)
  }
}
