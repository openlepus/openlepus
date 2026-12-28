///|
extern "C" fn descriptor_flags(fd : Int32, command : Int32) -> Int32 = "fcntl"

///|
test "echo send reports the descriptor error instead of a short write" {
  assert_eq(send_packet(-1, b"probe"), -9) // EBADF
}

///|
test "background polling preserves the final interactive deadline window" {
  assert_eq(poll_delay(100L, 50), 50)
  assert_eq(poll_delay(50L, 50), 45)
  assert_eq(poll_delay(6L, 50), 1)
  assert_eq(poll_delay(5L, 50), 5)
  assert_eq(poll_delay(20L, 5), 5)
  assert_eq(poll_delay(3L, 5), 3)
}

///|
async test "IPv4 loopback responds when the kernel permits ping sockets" {
  let identifier : FixedArray[Int32] = [0]
  let fd = open_socket(b"\x7f\x00\x00\x01", identifier)
  if fd == -13 || fd == -1 {
    let denied = try {
      probe("127.0.0.1") |> ignore
      false
    } catch {
      _ => true
    }
    assert_true(denied)
    return
  }
  guard fd >= 0 else { fail("unexpected socket error \{fd}") }
  ignore(@linux.close_fd(fd))
  assert_true(probe("127.0.0.1") is Reply(_))
  assert_true(probe_for_monitor("127.0.0.1") is Reply(_))
}

///|
#borrow(path)
extern "C" fn fixture_open(path : Bytes, flags : Int32) -> Int32 = "open"

///|
async fn fixture_probe(
  receive : (Int32, FixedArray[Byte], Int32, FixedArray[Int32], Bytes) -> Int32,
  poll_interval_ms~ : Int32 = 5,
) -> ProbeResult {
  probe_using(
    "127.0.0.1",
    (_, identifier) => {
      identifier[0] = 42
      fixture_open(b"/dev/null\x00", 0)
    },
    (_, _) => 0,
    receive,
    poll_interval_ms~,
  )
}

///|
async test "socket permission denial is an error and never sends" {
  let mut sent = false
  let denied = try {
    probe_using(
      "127.0.0.1",
      (_, _) => -13,
      (_, _) => {
        sent = true
        0
      },
      (_, _, _, _, _) => -11,
    )
    |> ignore
    false
  } catch {
    _ => true
  }
  assert_true(denied && !sent)
}

///|
async test "no reply reaches the deadline and closes the socket" {
  let mut fd = -1
  let mut attempts = 0
  let start = @linux.BootTime.milliseconds()
  let result = fixture_probe(
    (socket, _, _, _, _) => {
      fd = socket
      attempts += 1
      -11
    },
    poll_interval_ms=50,
  )
  let elapsed = @linux.BootTime.milliseconds() - start
  assert_true(result is NoReply)
  assert_true(elapsed >= 2000L && elapsed < 5000L)
  assert_true(attempts > 1 && attempts <= 42)
  assert_true(fd >= 0)
  assert_eq(descriptor_flags(fd, 1), -1)
}

///|
async test "cancellation closes the owned socket" {
  let mut fd = -1
  let cancelled = try {
    @async.with_timeout(20, () => {
      fixture_probe(
        (socket, _, _, _, _) => {
          fd = socket
          -11
        },
        poll_interval_ms=50,
      )
      |> ignore
    })
    false
  } catch {
    _ => true
  }
  assert_true(cancelled && fd >= 0)
  assert_eq(descriptor_flags(fd, 1), -1)
}

///|
async test "receive failures and truncated replies are errors" {
  for mode in [0, 1] {
    let mut fd = -1
    let failed = try {
      fixture_probe((socket, _, _, truncated, _) => {
        fd = socket
        if mode == 0 {
          -5
        } else {
          truncated[0] = 1
          0
        }
      })
      |> ignore
      false
    } catch {
      _ => true
    }
    assert_true(failed && fd >= 0)
    assert_eq(descriptor_flags(fd, 1), -1)
  }
}

///|
async test "kernel reply from an unexpected source is rejected" {
  let identifier : FixedArray[Int32] = [0]
  let available = open_socket(b"\x7f\x00\x00\x01", identifier)
  if available == -13 || available == -1 {
    return
  }
  guard available >= 0 else { fail("unexpected socket error \{available}") }
  ignore(@linux.close_fd(available))
  let mut fd = -1
  let failed = try {
    probe_with("127.0.0.1", (socket, data, capacity, truncated, _) => {
      fd = socket
      receive_packet(socket, data, capacity, truncated, b"\x7f\x00\x00\x02")
    })
    |> ignore
    false
  } catch {
    _ => true
  }
  assert_true(failed && fd >= 0)
  assert_eq(descriptor_flags(fd, 1), -1)
}

///|
async test "unrelated replies cannot exceed the response budget" {
  let mut reads = 0
  let failed = try {
    fixture_probe((_, _, _, truncated, _) => {
      reads += 1
      truncated[0] = 0
      0
    })
    |> ignore
    false
  } catch {
    _ => true
  }
  assert_true(failed)
  assert_eq(reads, 65)
}

///|
async test "reject noncanonical dotted addresses before opening a socket" {
  for target in ["127.00.0.1", "1.2.3", "256.2.3.4", "1..2.3"] {
    let message = try {
      ignore(probe(target))
      "unexpected success"
    } catch {
      err => err.to_string()
    }
    assert_true(message.contains("echo socket failed (errno 22)"))
  }
}
