///|
#borrow(source, target, kind, data)
extern "C" fn mount_raw(
  source : Bytes,
  target : Bytes,
  kind : Bytes,
  flags : UInt64,
  data : Bytes?,
) -> Int32 = "mount"

///|
extern "C" fn last_errno() -> Int32 = "moonbit_rt_get_errno"

///|
fn guest_start() -> Int32 {
  guard pid() == 1 else { return 1 }
  if mount_raw(b"proc\x00", b"/proc\x00", b"proc\x00", 2UL, None) != 0 ||
    mount_raw(b"devtmpfs\x00", b"/dev\x00", b"devtmpfs\x00", 2UL, None) != 0 ||
    mount_raw(
      b"tmpfs\x00",
      b"/run\x00",
      b"tmpfs\x00",
      14UL,
      Some(b"mode=0755\x00"),
    ) !=
    0 {
    last_errno()
  } else {
    0
  }
}

///|
extern "C" fn pid() -> Int32 = "getpid"

///|
extern "C" fn reboot(command : Int32) -> Int32 = "reboot"

///|
#borrow(out)
extern "C" fn clocks(out : FixedArray[Int64]) -> Int32 = "ntp_clock_sample"

///|
fn sample() -> (Int64, Int64) raise {
  let out : FixedArray[Int64] = [0L, 0L, 0L]
  for _ in 0..<100 {
    guard clocks(out) == 0 else { fail("clock sample failed") }
    if out[2] - out[0] <= 100000L {
      return ((out[0] + out[2]) / 2L, out[1])
    }
  }
  fail("clock sample uncertainty exceeds 100 us")
}

///|
priv struct Reference {
  boot_ns : Int64
  utc_ns : Int64
  mut shift_ns : Int64
  mut requests : Int32
}

///|
fn Reference::now(self : Reference) -> Int64 raise {
  let (boot, _) = sample()
  self.utc_ns + boot - self.boot_ns + self.shift_ns
}

///|
fn Reference::residual(self : Reference) -> Int64 raise {
  let (boot, utc) = sample()
  self.utc_ns + boot - self.boot_ns + self.shift_ns - utc
}

///|
async fn Reference::serve(self : Reference, server : @socket.UdpServer) -> Unit {
  for ;; {
    let (asked, peer) = server.recv(max_len=68)
    let received = self.now()
    self.requests += 1
    server.send(response(asked, received, self.now()), peer)
  }
}

///|
async fn publish(
  worker : @process.Process,
  revision : UInt64,
  last : Byte,
) -> Unit {
  // Independent fixed-width peer. Zero revokes all four addresses.
  let first = if last == 0 {
    b"\x00\x00\x00\x00"
  } else {
    Bytes::from_array([192, 0, 2, last])
  }
  let frame = revision.to_be_bytes() +
    first +
    b"\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00"
  @async.with_timeout(2000, () => {
    worker.stdin.write(frame)
    assert_eq(
      worker.stdout.read_exactly(32),
      worker.pid.to_uint64().to_be_bytes() + frame,
    )
  })
}

///|
async fn query() -> (Bytes, Bytes, Int64, Int64)? {
  let socket = @socket.UdpClient(@socket.Addr(@socket.IpAddr("10.42.0.1"), 123))
  defer socket.close()
  let (_, sent) = sample()
  let asked = request(sent)
  socket.send(asked)
  match @async.with_timeout_opt(500, () => socket.recv(max_len=68)) {
    Some(reply) => {
      let (_, received) = sample()
      Some((asked, reply, sent, received))
    }
    None => None
  }
}

///|
/// Observe the actual kernel clock against the independent monotonic anchor.
/// Do not accept a quality flag or a successful setter call as convergence.
async fn converge(reference : Reference, label : String) -> Unit {
  let start = sample().0
  let before = reference.residual()
  assert_true(before.abs() >= 5000000L)
  for ;; {
    if query() is Some((asked, reply, t1, t4)) {
      assert_eq(reply.length(), 48)
      assert_eq(reply[0], 0x24)
      assert_eq(reply[1], 3)
      assert_eq(reply[24:32], asked[40:48])
      assert_eq(read32(reply, 12), 0xc000027bU)
      assert_true(read32(reply, 8) >= 16U && read32(reply, 8) <= 65536U)
      assert_eq(reply[3], 0xf6) // advertised precision -10
      assert_true(time_at(reply, 40) >= time_at(reply, 32))
      let residual = reference.residual()
      let offset = (time_at(reply, 32) - t1 + (time_at(reply, 40) - t4)) / 2L
      let delay = t4 - t1 - (time_at(reply, 40) - time_at(reply, 32))
      // Scheduling asymmetry is bounded by half the measured network RTT.
      // Keep it separate from the direct RAW/realtime convergence check.
      assert_true(delay >= 0L && delay <= 100000000L)
      assert_true(offset.abs() <= delay / 2L + 1000000L)
      let root_distance = ((read32(reply, 4).to_int64() * 1000000000L) >> 16) /
        2L +
        ((read32(reply, 8).to_int64() * 1000000000L) >> 16)
      // A usable reply carries uncertainty; it is not proof of an exact
      // point estimate. Include the fixture's 100 us sampling uncertainty.
      assert_true(residual.abs() <= root_distance + 100000L)
      if residual.abs() <= 2000000L {
        println(
          "NTPTEST \{label} before_ns=\{before} after_ns=\{residual} client_offset_ns=\{offset} delay_ns=\{delay} upstream_requests=\{reference.requests}",
        )
        return
      }
    }
    guard sample().0 - start < 120000000000L else {
      fail("\{label} failed to converge, residual_ns=\{reference.residual()}")
    }
    @async.sleep(1000)
  }
}

///|
/// A separate test image may supply a read-only observer.
async fn probe_client() -> Unit {
  if @fs.exists("/probe") {
    @async.with_timeout(18000, () => {
      ignore(@process.run("/probe", [], accepted_exit_code=c => c == 0))
    })
  }
}

///|
async fn run() -> Unit {
  guard guest_start() == 0 else { fail("requires disposable guest PID 1") }
  assert_true(@fs.read_text("/proc/cmdline").contains("OPENLEPUS_NTP_TEST=1"))
  for
    args in [
      ["link", "set", "lo", "up"],
      ["addr", "add", "10.42.0.1/32", "dev", "lo"],
      ["addr", "add", "192.0.2.123/32", "dev", "lo"],
      ["addr", "add", "192.0.2.124/32", "dev", "lo"],
    ] {
    ignore(@process.run("/sbin/ip", args, accepted_exit_code=c => c == 0))
  }
  let (boot, utc) = sample()
  let reference : Reference = {
    boot_ns: boot,
    utc_ns: utc,
    shift_ns: 8000000L,
    requests: 0,
  }
  let upstream = @socket.UdpServer(
    @socket.Addr(@socket.IpAddr("192.0.2.123"), 123),
  )
  defer upstream.close()
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => reference.serve(upstream))
    let observer = @process.spawn(
      group,
      "/usr/sbin/lepus-ntpd",
      ["--pid-file=/run/ntp.pid", "10.42.0.1", "-"],
      stdin=FeedFromParent,
      stdout=Collect,
      no_wait=true,
      cancel_handler=@process.hard_cancel(),
    )
    defer observer.stdin.close()
    defer observer.stdout.close()
    assert_eq(observer.stdout.read_exactly(1), b"1")
    publish(observer, 1UL, 123)
    @async.with_timeout(5000, () => {
      while reference.requests == 0 {
        @async.sleep(100)
      }
    })
    let other = @socket.UdpServer(
      @socket.Addr(@socket.IpAddr("192.0.2.124"), 123),
    )
    defer other.close()
    publish(observer, 2UL, 124)
    let (packet, _) = @async.with_timeout(5000, () => other.recv(max_len=68))
    assert_eq(packet.length(), 48)
    let previous = reference.requests
    publish(observer, 3UL, 123)
    @async.with_timeout(5000, () => {
      while reference.requests == previous {
        @async.sleep(50)
      }
    })
    publish(observer, 4UL, 0)
    let baseline = reference.residual()
    @async.sleep(4000)
    assert_true((reference.residual() - baseline).abs() < 1000000L)
    let port = @socket.UdpServer(@socket.Addr(@socket.IpAddr("10.42.0.1"), 123))
    port.close()
    observer.cancel()
    ignore(observer.wait())
    println("NTPTEST ordinary worker probes without slewing or binding UDP 123")
    let worker = @process.spawn(
      group,
      "/usr/sbin/ntp-fixture",
      ["--pid-file=/run/ntp.pid", "10.42.0.1", "lan"],
      stdin=FeedFromParent,
      stdout=Collect,
      no_wait=true,
      cancel_handler=@process.hard_cancel(),
    )
    defer worker.stdin.close()
    defer worker.stdout.close()
    assert_eq(worker.stdout.read_exactly(1), b"1")
    assert_eq(query(), None)
    println("NTPTEST unsynchronized client receives no reply")
    publish(worker, 1UL, 123)
    converge(reference, "positive-slew")
    probe_client()
    reference.shift_ns -= 12000000L
    publish(worker, 2UL, 123)
    converge(reference, "negative-slew")
    probe_client()
    publish(worker, 3UL, 0)
    assert_eq(query(), None)
    println("NTPTEST revoked source stops LAN replies")
    let before = reference.residual()
    reference.shift_ns += 500000000L
    let count = reference.requests
    publish(worker, 4UL, 123)
    @async.with_timeout(5000, () => {
      while reference.requests == count {
        @async.sleep(100)
      }
    })
    @async.sleep(300)
    assert_eq(query(), None)
    assert_true((reference.residual() - before - 500000000L).abs() < 2000000L)
    println("NTPTEST large offset stays unsynchronized without a clock step")
    worker.cancel()
    ignore(worker.wait())
  })
}

///|
async fn main {
  try {
    run()
    println("NTPTEST PASS")
  } catch {
    error => println("NTPTEST FAIL \{error}")
  }
  if pid() == 1 {
    ignore(reboot(0x4321fedc)) // RB_POWER_OFF
  }
}
