///|
/// A revision belongs to one worker's private pipe. Four network-order
/// IPv4 slots follow it. All-zero slots at the end mean absent.
pub const TIME_FRAME = 24

///|
#derive(Eq, Debug)
pub(all) struct TimeSources {
  revision : UInt64
  addresses : Array[String]
}

///|
pub fn TimeSources::encode(self : TimeSources) -> Bytes raise {
  guard self.revision > 0UL && self.addresses.length() <= 4 else {
    fail("invalid time source revision or count")
  }
  let mut frame = self.revision.to_be_bytes()
  for i in 0..<4 {
    if self.addresses.get(i) is Some(ip) {
      guard @model.ipv4_bytes(ip) is Some(raw) &&
        raw[0] is (1..<=223) &&
        raw[0] != 127 &&
        !self.addresses[:i].contains(ip) else {
        fail("invalid time source")
      }
      frame += raw
    } else {
      frame += b"\x00\x00\x00\x00"
    }
  }
  frame
}

///|
pub fn TimeSources::decode(
  frame : Bytes,
  expected : UInt64,
) -> TimeSources raise {
  guard frame.length() == TIME_FRAME else { fail("invalid time source frame") }
  let addresses = []
  for i = 8; i < TIME_FRAME; i = i + 4 {
    if frame[i] == 0 {
      break
    }
    addresses.push(
      "\{frame[i].to_int()}.\{frame[i+1].to_int()}.\{frame[i+2].to_int()}.\{frame[i+3].to_int()}",
    )
  }
  let sources = TimeSources::{ revision: expected, addresses, }
  guard sources.encode() == frame else {
    fail("stale or malformed time source frame")
  }
  sources
}

///|
pub fn TimeSources::installed(self : TimeSources, pid : Int32) -> Bytes raise {
  guard pid > 1 else { fail("invalid clock worker") }
  pid.to_uint64().to_be_bytes() + self.encode()
}

///|
test "time source readback binds a complete set to one worker and revision" {
  let a : TimeSources = {
    revision: 1UL,
    addresses: ["192.0.2.1", "192.0.2.2", "192.0.2.3", "192.0.2.4"],
  }
  let frame = a.encode()
  assert_eq(TimeSources::decode(frame, 1UL), a)
  assert_not_eq(a.installed(12), a.installed(13))
  assert_not_eq(a.installed(12), { ..a, revision: 3UL, }.installed(12))
  let empty : TimeSources = { revision: 2UL, addresses: [], }
  assert_eq(TimeSources::decode(empty.encode(), 2UL), empty)
  for
    invalid in [
      frame,
      empty.encode()[:16].to_owned() + frame[16:].to_owned(),
      b"",
    ] {
    assert_true(
      (Some(TimeSources::decode(invalid, 2UL)) catch { _ => None }) is None,
    )
  }
  for
    addresses in [
      ["127.0.0.1"],
      ["0.0.0.0"],
      ["224.0.0.1"],
      ["192.0.2.1", "192.0.2.1"],
      [..a.addresses, "192.0.2.5"],
    ] {
    assert_true(
      (Some(TimeSources::{ ..a, addresses, }.encode()) catch { _ => None })
      is None,
    )
  }
}

///|
/// Check the complete set before it crosses the controller boundary.
fn valid_sources(addresses : Array[String]) -> Bool {
  let sources : TimeSources = { revision: 1UL, addresses, }
  ignore(sources.encode()) catch {
    _ => return false
  }
  true
}

///|
pub fn TimeSources::publish(self : TimeSources, fd : Int32) -> Bool {
  let packet = self.encode() catch { _ => return false }
  control_write(fd, packet) == TIME_FRAME.to_int64()
}

///|
/// The clock worker uses the same PID-bound readback as the foreground
/// pipe. Only an exact acknowledgement can complete the endpoint request.
pub fn TimeSources::readback(
  self : TimeSources,
  fd : Int32,
  pid : Int32,
) -> NativeMessage {
  let expected = self.installed(pid) catch { _ => return Closed }
  let packet = FixedArray::make(expected.length(), b'\x00')
  let n = control_read(
    fd,
    packet,
    packet.length().to_uint64(),
    MSG_DONTWAIT | MSG_TRUNC,
  )
  if n < 0L && receive_idle() {
    return Idle
  }
  guard n == expected.length().to_int64() &&
    Bytes::from_array(packet) == expected else {
    return Closed
  }
  Endpoint(1L, Clock, Ready(pid))
}
