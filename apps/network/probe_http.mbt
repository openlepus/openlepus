///|
/// Read a complete page over a new connection. The firmware closes after
/// the response. Bound both the body and the wait for EOF.
async fn probe_page(address : @socket.Addr) -> Int64 {
  @async.with_timeout(3000, () => {
    let start = @async.now()
    let tcp = @socket.Tcp::connect(address)
    defer tcp.close()
    tcp.write(b"GET / HTTP/1.1\r\nHost: 10.0.2.15\r\nConnection: close\r\n\r\n")
    let response = @buffer.Buffer()
    while tcp.read() is Some(bytes) {
      guard bytes.length() <= 65536 - response.length() else {
        fail("oversized rescue response")
      }
      response.write_bytesview(bytes)
    }
    let page = response.to_bytes()
    guard page.has_prefix(b"HTTP/1.0 200 OK\r\nContent-Type: text/html") &&
      page.find(b"\r\n\r\n<!doctype html>") is Some(_) &&
      page.find(b"</html>") is Some(_) else {
      fail("incomplete rescue page")
    }
    @async.now() - start
  })
}

///|
/// Framing is independent of TCP segmentation. Read through exactly one
/// frame, including the response headers only on the initial observation.
async fn probe_event(tcp : @socket.Tcp, first~ : Bool) -> @rescue.Observation {
  let data = []
  for i in 0..<512 {
    let byte = tcp.read_exactly(1)[0]
    data.push(byte)
    if byte == b'\n' && i > 0 && data[i - 1] == b'\n' {
      let frame = Bytes::from_array(data)
      let start = if first {
        guard frame.has_prefix(
            b"HTTP/1.0 200 OK\r\nContent-Type: text/event-stream\r\n",
          ) &&
          frame.find(b"\r\n\r\n") is Some(at) else {
          fail("invalid event stream")
        }
        at + 4
      } else {
        0
      }
      guard frame[start:].has_prefix(b"data: ") &&
        @rescue.Observation::parse(@utf8.decode(frame[start + 6:i - 1]))
        is Some(value) else {
        fail("invalid rescue observation")
      }
      return value
    }
  }
  fail("oversized event")
}

///|
async fn probe_stream(address : @socket.Addr, ready : (Int64) -> Unit) -> Int64 {
  let start = @async.now()
  let tcp = @async.with_timeout(3000, () => @socket.Tcp::connect(address))
  defer tcp.close()
  let first = @async.with_timeout(3000, () => {
    tcp.write(
      b"GET /events HTTP/1.1\r\nHost: 10.0.2.15\r\nAccept: text/event-stream\r\n\r\n",
    )
    probe_event(tcp, first=true)
  })
  let mut last = @async.now()
  guard first.stage == Idle && last - start < 3000L else {
    fail("unexpected initial rescue state")
  }
  ready(last - start)
  println("probe media=\{first.media.code()}")
  let mut worst = 0L
  for _ in 0..<2 {
    let next = @async.with_timeout(10000, () => probe_event(tcp, first=false))
    let now = @async.now()
    let gap = now - last
    guard next == first && gap >= 4000L && gap < 10000L else {
      fail("unexpected heartbeat after \{gap} ms")
    }
    worst = worst.max(gap)
    last = now
  }
  worst
}
