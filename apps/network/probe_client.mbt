///|
/// A connected socket admits replies from the selected peer only. Five
/// bytes distinguish an exact four-byte reply from a truncated datagram.
async fn expect_probe(client : @socket.UdpClient, expected : Bytes) -> Unit {
  guard client.recv(max_len=5) == expected else { fail("wrong probe reply") }
}

///|
async fn expect_quiet(client : @socket.UdpClient) -> Unit {
  guard @async.with_timeout_opt(300, () => client.recv(max_len=5)) is None else {
    fail("unexpected probe reply")
  }
}

///|
/// The default EFI image may reject the unopened port with ICMP.
async fn probe_control(client : @socket.UdpClient) -> Unit {
  client.send(b"WR\x00\xff")
  expect_quiet(client) catch {
    @os_error.OsError(ConnectionRefused, ..) => ()
    err => raise err
  }
}

///|
async fn abandon_probe(target : @socket.Addr) -> Unit {
  let client = @socket.UdpClient(target)
  defer client.close()
  client.send(b"WR\xff\x00")
  @async.with_timeout(1000, () => expect_probe(client, b"AC\xff\x00"))
}

///|
/// Invoke the competing operation only after the acknowledgement. No
/// subsequent UDP request from this socket can drive the deferred reply.
async fn exchange_probe(
  client : @socket.UdpClient,
  nonce : Bytes,
  after_ack : async () -> Unit,
) -> (Int64, Int64) {
  @async.with_timeout(2000, () => {
    let start = @async.now()
    client.send(b"WR" + nonce)
    expect_probe(client, b"AC" + nonce)
    let ack = @async.now() - start
    after_ack()
    expect_probe(client, b"TM" + nonce)
    let timer = @async.now() - start
    // The two guests use independent emulated clocks.
    guard timer >= 175L && timer < 2000L else {
      fail("unexpected probe delay \{timer} ms")
    }
    (ack, timer)
  })
}

///|
async fn idle_probe(
  client : @socket.UdpClient,
  target : @socket.Addr,
) -> (Int64, Int64) {
  // Keep the next source port allocated before closing the first one.
  abandon_probe(target)
  @async.sleep(250)
  for bytes in [b"WRa", b"WRabc", b"wrab", b"TMab"] {
    client.send(bytes)
  }
  expect_quiet(client)
  let other = @socket.UdpClient(target)
  defer other.close()
  let (ack, timer) = exchange_probe(client, b"\x00\xff", () => {
    other.send(b"WRab")
  })
  // A delayed acknowledgement immediately followed by the timer would
  // pass a check based on the total round trip alone. Allow TCG jitter.
  guard ack < 150L && timer - ack >= 100L else {
    fail("probe replies not separated ack=\{ack} ms timer=\{timer} ms")
  }
  expect_quiet(other)
  expect_quiet(client)
  (ack, timer)
}

///|
const PROBE_RUNS = 26

///|
/// The control uses the same page requests and cadence with the UDP timer
/// replaced by a sleep. Limit overlap to one page and one event stream.
async fn probe_load(
  client : @socket.UdpClient,
  control~ : Bool,
  http~ : @socket.Addr?,
) -> (Int64, Int64, Int64) {
  let mut worst_ack = 0L
  let mut worst_timer = 0L
  let mut worst_page = 0L
  let mut pages = 0
  @async.with_task_group(group => {
    for i in 0..<PROBE_RUNS {
      let start = @async.now()
      let mut page = None
      fn fetch() -> Unit {
        if http is Some(address) && i % 4 == 0 {
          page = Some(group.spawn(() => probe_page(address)))
        }
      }
      if control {
        fetch()
        @async.sleep(@probe.DELAY_MS.reinterpret_as_int())
      } else {
        let nonce = Bytes::from_array([0xab, i.to_byte()])
        let (ack, timer) = exchange_probe(client, nonce, () => fetch())
        worst_ack = worst_ack.max(ack)
        worst_timer = worst_timer.max(timer)
      }
      if page is Some(task) {
        worst_page = worst_page.max(task.wait())
        pages += 1
      }
      // Keep the measured load active for two five-second heartbeats.
      let left = start + 400L - @async.now()
      if http is Some(_) && left > 0 {
        @async.sleep(left.to_int())
      }
    }
  })
  let expected = if http is Some(_) { 7 } else { 0 }
  guard pages == expected else { fail("read \{pages} of \{expected} pages") }
  (worst_ack, worst_timer, worst_page)
}

///|
async fn probe_client(target : @socket.Addr, peer : String) -> Unit {
  let client = @socket.UdpClient(target)
  defer client.close()
  let control = peer == "control"
  let (ack, timer) = if control {
    probe_control(client)
    (0L, 0L)
  } else {
    idle_probe(client, target)
  }
  println("probe idle peer=\{peer} ack_ms=\{ack} timer_ms=\{timer}")
  let http = if peer == "linux" {
    None
  } else {
    Some(@socket.Addr(target.ip, 80))
  }
  @async.with_task_group(group => {
    let mut first = 0L
    let events = if http is Some(address) {
      let ready = @async.Semaphore(1, initial_value=0)
      let stream = group.spawn(() => {
        probe_stream(address, ms => {
          first = ms
          ready.release()
        })
      })
      ready.acquire()
      Some(stream)
    } else {
      None
    }
    let (ack, timer, page) = probe_load(client, control~, http~)
    let heartbeat = if events is Some(task) { task.wait() } else { 0L }
    println(
      "probe load peer=\{peer} runs=\{PROBE_RUNS} ack_ms=\{ack} timer_ms=\{timer} http_ms=\{page} first_ms=\{first} heartbeat_ms=\{heartbeat}",
    )
  })
  println("probe pass peer=\{peer}")
}
