///|
extern "C" fn descriptor_flags(fd : Int32, command : Int32) -> Int32 = "fcntl"

///|
async test "no reply reaches the deadline and closes the socket" {
  let mut fd = -1
  let start = @linux.BootTime.milliseconds()
  let result = probe_with("127.0.0.1", (socket, _, _, _, _) => {
    fd = socket
    -11
  })
  let elapsed = @linux.BootTime.milliseconds() - start
  assert_true(result is NoReply)
  assert_true(elapsed >= 2000L && elapsed < 5000L)
  assert_true(fd >= 0)
  assert_eq(descriptor_flags(fd, 1), -1)
}

///|
async test "cancellation closes the owned socket" {
  let mut fd = -1
  let cancelled = try {
    @async.with_timeout(20, () => {
      probe_with("127.0.0.1", (socket, _, _, _, _) => {
        fd = socket
        -11
      })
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
      probe_with("127.0.0.1", (socket, _, _, truncated, _) => {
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
  let mut fd = -1
  let failed = try {
    probe_with("127.0.0.1", (socket, data, capacity, truncated, _) => {
      fd = socket
      receive_packet(socket, data, capacity, truncated, b"127.0.0.2\x00")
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
    probe_with("127.0.0.1", (_, _, _, truncated, _) => {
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
