///|
#borrow(target, identifier)
extern "C" fn open_socket(
  target : Bytes,
  identifier : FixedArray[Int32],
) -> Int32 = "openlepus_echo_open"

///|
#borrow(data)
extern "C" fn send_packet(fd : Int32, data : Bytes, length : Int32) -> Int32 = "openlepus_echo_send"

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
/// One bounded IPv4 echo probe. Numeric addresses only; DNS is separate.
/// Operational errors raise, while a working socket with no reply returns
/// NoReply. The caller owns presentation and authorization.
pub async fn probe(target : String) -> ProbeResult {
  probe_with(target, receive_packet)
}

///|
async fn probe_with(
  target : String,
  receive : (Int32, FixedArray[Byte], Int32, FixedArray[Int32], Bytes) -> Int32,
) -> ProbeResult {
  probe_using(target, open_socket, send_packet, receive)
}

///|
async fn probe_using(
  target : String,
  open : (Bytes, FixedArray[Int32]) -> Int32,
  send : (Int32, Bytes, Int32) -> Int32,
  receive : (Int32, FixedArray[Byte], Int32, FixedArray[Int32], Bytes) -> Int32,
) -> ProbeResult {
  guard target.length() <= 15 && target.iter().all(c => c is ('0'..<='9' | '.')) else {
    fail("invalid IPv4 address")
  }
  let identifier : FixedArray[Int32] = [0]
  let address = @utf8.encode(target + "\u0000")
  let fd = open(address, identifier)
  guard fd >= 0 else { fail("echo socket failed (errno \{-fd})") }
  defer ignore(@linux.close_fd(fd))
  let id = identifier[0].to_uint16()
  let payload = b"OpenLepus"
  let request = @echo.echo_request(id, 1, payload[:]).unwrap()
  let start = @linux.BootTime.milliseconds()
  let sent = send(fd, request, request.length())
  guard sent == 0 else { fail("echo send failed (errno \{-sent})") }
  let buffer = FixedArray::make(73, b'\x00')
  let truncated : FixedArray[Int32] = [0]
  let mut packets = 0
  for ;; {
    let now = @linux.BootTime.milliseconds()
    if now - start >= 2000L {
      return NoReply
    }
    let count = receive(fd, buffer, buffer.length(), truncated, address)
    if count == -11 {
      @async.sleep(5)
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
