///|
extern "C" fn open_socket() -> Int32 = "openlepus_route_open"

///|
#borrow(data)
extern "C" fn send(fd : Int32, data : Bytes, length : Int32) -> Int32 = "openlepus_route_send"

///|
#borrow(data, meta)
extern "C" fn receive(
  fd : Int32,
  data : FixedArray[Byte],
  capacity : Int32,
  meta : FixedArray[Int32],
) -> Int32 = "openlepus_route_receive"

///|
/// One socket and sequence per transaction. No partial snapshot escapes.
/// Nonblocking reads yield to the scheduler and are bounded by boot time.
pub async fn dump(
  kind : @route.ObjectKind,
  sequence : UInt32,
) -> Array[@route.Event] {
  retry_dump(kind, sequence, receive)
}

///|
async fn retry_dump(
  kind : @route.ObjectKind,
  sequence : UInt32,
  receive_packet : (Int32, FixedArray[Byte], Int32, FixedArray[Int32]) -> Int32,
) -> Array[@route.Event] {
  // Each attempt owns a new socket and snapshot. Do not retry errors other
  // than the kernel's explicit dump interruption.
  for attempt in 0..<3 {
    match
      dump_with(kind, sequence + attempt.reinterpret_as_uint(), receive_packet) {
      Some(events) => return events
      None => ()
    }
  }
  fail("netlink dump repeatedly interrupted")
}

///|
async fn dump_with(
  kind : @route.ObjectKind,
  sequence : UInt32,
  receive_packet : (Int32, FixedArray[Byte], Int32, FixedArray[Int32]) -> Int32,
) -> Array[@route.Event]? {
  let fd = open_socket()
  guard fd >= 0 else { fail("netlink socket unavailable") }
  defer ignore(@linux.close_fd(fd))
  read_dump(fd, kind, sequence, receive_packet)
}

///|
async fn read_dump(
  fd : Int32,
  kind : @route.ObjectKind,
  sequence : UInt32,
  receive_packet : (Int32, FixedArray[Byte], Int32, FixedArray[Int32]) -> Int32,
) -> Array[@route.Event]? {
  let request = @wire.encode(@route.request(kind, sequence))
  guard send(fd, request, request.length()) == 0 else {
    fail("netlink request failed")
  }
  let transaction = @core_netlink.Dump::new(sequence, kind)
  let deadline = @linux.BootTime.milliseconds() + 2000L
  let buffer = FixedArray::make(65536, b'\x00')
  let meta : FixedArray[Int32] = [0, 0]
  for ;; {
    guard @linux.BootTime.milliseconds() < deadline else {
      fail("netlink timeout")
    }
    let count = receive_packet(fd, buffer, buffer.length(), meta)
    if count == -11 {
      @async.sleep(5)
      continue
    }
    guard count >= 0 else { fail("netlink receive failed") }
    transaction.accept(
      Bytes::from_array(buffer[:count]),
      kernel=meta[0] == 1,
      truncated=meta[1] == 1,
    )
    match transaction.status() {
      Pending => continue
      Failed(_) if transaction.interrupted() => return None
      _ => return Some(transaction.result())
    }
  }
}
