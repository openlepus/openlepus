///|
extern "C" fn descriptor_flags(fd : Int32, command : Int32) -> Int32 = "fcntl"

///|
async test "interrupted dumps retry without returning the discarded snapshot" {
  let mut reads = 0
  let link = @scenarios.link()
  let packets = [
    @wire.encode({ ..link, header: { ..link.header, sequence: 100U, }, }),
    @wire.encode(@scenarios.control(3, sequence=100U, flags=0x10)),
    @wire.encode(@scenarios.control(3, sequence=101U)),
  ]
  let events = retry_dump(@route.Links, 100U, (_, buffer, _, meta) => {
    let bytes = packets[reads]
    reads += 1
    for i in 0..<bytes.length() {
      buffer[i] = bytes[i]
    }
    meta[0] = 1
    meta[1] = 0
    bytes.length()
  })
  assert_eq(reads, 3)
  assert_eq(events.length(), 0)
}

///|
async test "repeated interruptions stop after three attempts" {
  let mut reads = 0
  let packets = [
    @wire.encode(@scenarios.control(3, sequence=200U, flags=0x10)),
    @wire.encode(@scenarios.control(3, sequence=201U, flags=0x10)),
    @wire.encode(@scenarios.control(3, sequence=202U, flags=0x10)),
  ]
  let failed = try {
    retry_dump(@route.Links, 200U, (_, buffer, _, meta) => {
      let bytes = packets[reads]
      reads += 1
      for i in 0..<bytes.length() {
        buffer[i] = bytes[i]
      }
      meta[0] = 1
      meta[1] = 0
      bytes.length()
    })
    |> ignore
    false
  } catch {
    _ => true
  }
  assert_true(failed)
  assert_eq(reads, 3)
}

///|
async test "cancellation closes the owned descriptor" {
  let mut fd = -1
  let cancelled = try {
    @async.with_timeout(20, () => {
      dump_with(@route.Links, 42U, (socket, _, _, _) => {
        fd = socket
        -11
      })
      |> ignore
    })
    false
  } catch {
    _ => true
  }
  assert_true(cancelled)
  assert_true(fd >= 0)
  assert_eq(descriptor_flags(fd, 1), -1)
}

///|
async test "receive failures and rejected sender do not produce a snapshot" {
  for mode in [0, 1, 2] {
    let mut descriptor = -1
    let mut reads = 0
    let failed = try {
      retry_dump(@route.Links, 43U, (socket, buffer, _, meta) => {
        descriptor = socket
        reads += 1
        match mode {
          0 => -5
          1 => {
            meta[0] = 0
            meta[1] = 0
            buffer[0] = 1
            1
          }
          _ => {
            meta[0] = 1
            meta[1] = 1
            buffer[0] = 1
            1
          }
        }
      })
      |> ignore
      false
    } catch {
      _ => true
    }
    assert_true(failed)
    assert_eq(reads, 1)
    assert_true(descriptor >= 0)
    assert_eq(descriptor_flags(descriptor, 1), -1)
  }
}

///|
async test "unresponsive receive reaches its deadline and closes the socket" {
  let mut descriptor = -1
  let start = @linux.BootTime.milliseconds()
  let failed = try {
    dump_with(@route.Links, 44U, (socket, _, _, _) => {
      descriptor = socket
      -11
    })
    |> ignore
    false
  } catch {
    _ => true
  }
  let elapsed = @linux.BootTime.milliseconds() - start
  assert_true(failed && descriptor >= 0)
  assert_true(elapsed >= 2000L && elapsed < 5000L)
  assert_eq(descriptor_flags(descriptor, 1), -1)
}

///|
async test "kernel datagram truncation is detected before decoding" {
  let fd = open_socket()
  guard fd >= 0 else { fail("cannot open netlink") }
  defer ignore(@linux.close_fd(fd))
  let request = @wire.encode(@route.request(@route.Links, 45U))
  assert_eq(send(fd, request, request.length()), 0)
  let bytes = FixedArray::make(8, b'\x00')
  let meta : FixedArray[Int32] = [0, 0]
  let mut count = -11
  for _ in 0..<200 {
    count = receive(fd, bytes, bytes.length(), meta)
    if count != -11 {
      break
    }
    @async.sleep(5)
  }
  assert_eq(count, 8)
  assert_eq(meta[0], 1)
  assert_eq(meta[1], 1)
}
