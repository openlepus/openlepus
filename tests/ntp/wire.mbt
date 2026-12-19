///|
/// Independent wire fixture: deliberately imports no OpenLepus NTP codec,
/// clock adapter or quality calculation.
const EPOCH : Int64 = 2208988800L

///|
fn read32(data : Bytes, at : Int32) -> UInt32 {
  (data[at].to_uint() << 24) |
  (data[at + 1].to_uint() << 16) |
  (data[at + 2].to_uint() << 8) |
  data[at + 3].to_uint()
}

///|
fn put32(data : FixedArray[Byte], at : Int32, value : UInt32) -> Unit {
  for i in 0..<4 {
    data[at + i] = (value >> ((3 - i) * 8)).to_byte()
  }
}

///|
fn put_time(data : FixedArray[Byte], at : Int32, ns : Int64) -> Unit {
  put32(data, at, (ns / 1000000000L + EPOCH).to_uint())
  put32(data, at + 4, (((ns % 1000000000L) << 32) / 1000000000L).to_uint())
}

///|
fn time_at(data : Bytes, at : Int32) -> Int64 {
  (read32(data, at).to_int64() - EPOCH) * 1000000000L +
  ((read32(data, at + 4).to_int64() * 1000000000L) >> 32)
}

///|
fn request(ns : Int64) -> Bytes {
  let packet = FixedArray::make(48, b'\x00')
  packet[0] = 0x23
  packet[2] = 4
  put_time(packet, 40, ns)
  Bytes::from_array(packet[:])
}

///|
fn response(asked : Bytes, received : Int64, transmit : Int64) -> Bytes raise {
  assert_eq(asked.length(), 48)
  assert_eq(asked[0].to_int() & 7, 3)
  let packet = FixedArray::make(48, b'\x00')
  packet[0] = 0x24
  packet[1] = 2
  packet[2] = 4
  packet[3] = 0xec // precision -20
  put32(packet, 8, 16U)
  put32(packet, 12, 0xc0000201U)
  put_time(packet, 16, received)
  for i in 0..<8 {
    packet[24 + i] = asked[40 + i]
  }
  put_time(packet, 32, received)
  put_time(packet, 40, transmit)
  Bytes::from_array(packet[:])
}
