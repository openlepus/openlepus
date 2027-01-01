///|
#borrow(target, identifier)
extern "C" fn open_socket(
  target : Bytes,
  identifier : FixedArray[Int32],
) -> Int32 = "openlepus_echo_open"

///|
#borrow(data)
extern "C" fn send_bytes(
  fd : Int32,
  data : Bytes,
  length : UInt64,
  flags : Int32,
) -> Int64 = "send"

///|
fn send_packet(fd : Int32, data : Bytes) -> Int32 {
  let sent = send_bytes(fd, data, data.length().to_uint64(), 0x40) // MSG_DONTWAIT
  if sent < 0L {
    return -@linux.last_errno()
  }
  if sent == data.length().to_int64() {
    0
  } else {
    -5 // EIO
  }
}

///|
#borrow(data, truncated, target)
extern "C" fn receive_packet(
  fd : Int32,
  data : FixedArray[Byte],
  capacity : Int32,
  truncated : FixedArray[Int32],
  target : Bytes,
) -> Int32 = "openlepus_echo_receive"

///|
pub(all) enum ProbeResult {
  Reply(Int64) // elapsed boot-time milliseconds
  NoReply
}

///|
/// Time allowed for an echo reply after starting a probe.
pub const REPLY_TIMEOUT_MS : Int32 = 2000

///|
/// One bounded IPv4 echo probe. Numeric addresses only; DNS is separate.
/// Operational errors raise, while a working socket with no reply returns
/// NoReply. The caller owns presentation and authorization.
pub async fn probe(target : String) -> ProbeResult {
  probe_with(target, receive_packet)
}

///|
/// Background status does not expose RTT and uses whole-second timestamps.
/// A longer poll interval reduces idle wakeups while retaining the deadline.
pub async fn probe_for_monitor(target : String) -> ProbeResult {
  probe_with(
    target,
    receive_packet,
    poll_interval_ms=50,
    payload=b"OpenLepus-Gateway",
  )
}

///|
/// Preserve the interactive poll window immediately before the deadline.
fn poll_delay(remaining : Int64, interval : Int32) -> Int32 {
  if interval > 5 && remaining > 5L && remaining <= interval.to_int64() {
    (remaining - 5L).to_int()
  } else {
    remaining.min(interval.to_int64()).to_int()
  }
}

///|
async fn probe_with(
  target : String,
  receive : (Int32, FixedArray[Byte], Int32, FixedArray[Int32], Bytes) -> Int32,
  poll_interval_ms~ : Int32 = 5,
  payload~ : Bytes = b"OpenLepus",
) -> ProbeResult {
  probe_using(
    target,
    open_socket,
    send_packet,
    receive,
    poll_interval_ms~,
    payload~,
  )
}

///|
async fn probe_using(
  target : String,
  open : (Bytes, FixedArray[Int32]) -> Int32,
  send : (Int32, Bytes) -> Int32,
  receive : (Int32, FixedArray[Byte], Int32, FixedArray[Int32], Bytes) -> Int32,
  poll_interval_ms~ : Int32 = 5,
  payload~ : Bytes = b"OpenLepus",
) -> ProbeResult {
  guard poll_interval_ms is (1..<=100) else {
    fail("invalid echo poll interval")
  }
  guard target.length() <= 15 && target.iter().all(c => c is ('0'..<='9' | '.')) else {
    fail("invalid IPv4 address")
  }
  let identifier : FixedArray[Int32] = [0]
  guard @model.ipv4_bytes(target) is Some(address) else {
    fail("echo socket failed (errno 22)")
  }
  let fd = open(address, identifier)
  guard fd >= 0 else { fail("echo socket failed (errno \{-fd})") }
  defer ignore(@linux.close_fd(fd))
  let id = identifier[0].to_uint16()
  let request = @echo.echo_request(id, 1, payload[:]).unwrap()
  let start = @linux.BootTime.milliseconds()
  let sent = send(fd, request)
  guard sent == 0 else { fail("echo send failed (errno \{-sent})") }
  let buffer = FixedArray::make(73, b'\x00')
  let truncated : FixedArray[Int32] = [0]
  let mut packets = 0
  for ;; {
    let now = @linux.BootTime.milliseconds()
    if now - start >= REPLY_TIMEOUT_MS.to_int64() {
      return NoReply
    }
    let count = receive(fd, buffer, buffer.length(), truncated, address)
    if count == -11 {
      let remaining = REPLY_TIMEOUT_MS.to_int64() -
        (@linux.BootTime.milliseconds() - start)
      if remaining > 0L {
        // Keep the final check as close to the deadline as interactive ping,
        // so a late valid reply is not lost in the wider monitoring interval.
        @async.sleep(poll_delay(remaining, poll_interval_ms))
      }
      continue
    }
    guard count >= 0 else { fail("echo receive failed (errno \{-count})") }
    guard truncated[0] == 0 else { fail("echo response truncated") }
    packets += 1
    guard packets <= 64 else { fail("echo response limit exceeded") }
    if @echo.matches_echo_reply(
        Bytes::from_array(buffer[:count])[:],
        id,
        1,
        payload[:],
      ) {
      return Reply(@linux.BootTime.milliseconds() - start)
    }
  }
}
