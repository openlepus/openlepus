///|
/// The two-bit leap indicator. Only NoWarning may be served as synchronized
/// time; a pending leap still describes a valid clock.
#derive(Eq, Debug)
pub(all) enum Leap {
  NoWarning
  AddSecond
  SubtractSecond
  Unsynchronized
}

///|
fn Leap::code(self : Leap) -> Int32 {
  match self {
    NoWarning => 0
    AddSecond => 1
    SubtractSecond => 2
    Unsynchronized => 3
  }
}

///|
fn leap_from(code : Int32) -> Leap {
  match code {
    0 => NoWarning
    1 => AddSecond
    2 => SubtractSecond
    _ => Unsynchronized
  }
}

///|
/// NTP mode. This implementation exchanges client and server packets and
/// rejects the control and private modes instead of guessing their layout.
#derive(Eq, Debug)
pub(all) enum Mode {
  SymmetricActive
  SymmetricPassive
  Client
  Server
  Broadcast
  Control
  Private
}

///|
fn Mode::code(self : Mode) -> Int32 {
  match self {
    SymmetricActive => 1
    SymmetricPassive => 2
    Client => 3
    Server => 4
    Broadcast => 5
    Control => 6
    Private => 7
  }
}

///|
fn mode_from(code : Int32) -> Mode? {
  match code {
    1 => Some(SymmetricActive)
    2 => Some(SymmetricPassive)
    3 => Some(Client)
    4 => Some(Server)
    5 => Some(Broadcast)
    6 => Some(Control)
    7 => Some(Private)
    _ => None
  }
}

///|
/// One NTPv4 packet without extension fields or a MAC. A fixed 48-byte
/// header keeps the first implementation within the RFC 5905 base format.
#derive(Eq, Debug)
pub(all) struct Packet {
  leap : Leap
  version : Int32
  mode : Mode
  stratum : Int32
  poll : Int32
  precision : Int32
  root_delay : UInt32
  root_dispersion : UInt32
  reference_id : UInt32
  reference : Timestamp
  origin : Timestamp
  receive : Timestamp
  transmit : Timestamp
}

///|
pub const HEADER_BYTES : Int32 = 48

///|
fn read_uint32(data : Bytes, offset : Int32) -> UInt32 {
  (data[offset].to_uint() << 24) |
  (data[offset + 1].to_uint() << 16) |
  (data[offset + 2].to_uint() << 8) |
  data[offset + 3].to_uint()
}

///|
fn read_timestamp(data : Bytes, offset : Int32) -> Timestamp {
  {
    seconds: read_uint32(data, offset),
    fraction: read_uint32(data, offset + 4),
  }
}

///|
fn signed_byte(value : Byte) -> Int32 {
  let number = value.to_int()
  if number >= 128 {
    number - 256
  } else {
    number
  }
}

///|
/// Parse only the base header. A longer datagram may carry extension fields
/// or a MAC; the caller must decide whether to accept it rather than letting
/// this function silently ignore trailing bytes.
pub fn parse(data : Bytes) -> Packet? {
  guard data.length() == HEADER_BYTES else { return None }
  let first = data[0].to_int()
  let leap = leap_from(first >> 6)
  let version = (first >> 3) & 7
  guard version is (3 | 4) else { return None }
  guard mode_from(first & 7) is Some(mode) else { return None }
  let stratum = data[1].to_int()
  guard stratum is (0..<=16) else { return None }
  let poll = signed_byte(data[2])
  let precision = signed_byte(data[3])
  Some({
    leap,
    version,
    mode,
    stratum,
    poll,
    precision,
    root_delay: read_uint32(data, 4),
    root_dispersion: read_uint32(data, 8),
    reference_id: read_uint32(data, 12),
    reference: read_timestamp(data, 16),
    origin: read_timestamp(data, 24),
    receive: read_timestamp(data, 32),
    transmit: read_timestamp(data, 40),
  })
}

///|
fn write_timestamp(buffer : @buffer.Buffer, value : Timestamp) -> Unit {
  buffer.write_uint_be(value.seconds)
  buffer.write_uint_be(value.fraction)
}

///|
pub fn Packet::encode(self : Packet) -> Bytes {
  let buffer = @buffer.Buffer(capacity=HEADER_BYTES)
  buffer.write_byte(
    ((self.leap.code() << 6) | (self.version << 3) | self.mode.code()).to_byte(),
  )
  buffer.write_byte(self.stratum.to_byte())
  buffer.write_byte(self.poll.to_byte())
  buffer.write_byte(self.precision.to_byte())
  buffer.write_uint_be(self.root_delay)
  buffer.write_uint_be(self.root_dispersion)
  buffer.write_uint_be(self.reference_id)
  write_timestamp(buffer, self.reference)
  write_timestamp(buffer, self.origin)
  write_timestamp(buffer, self.receive)
  write_timestamp(buffer, self.transmit)
  buffer.to_bytes()
}

///|
/// A client request carries only the transmit timestamp. Every other field
/// is zero so a server cannot mistake stale data for a peer's state.
pub fn request(transmit : Timestamp) -> Packet {
  {
    leap: NoWarning,
    version: 4,
    mode: Client,
    stratum: 0,
    poll: 4,
    precision: 0,
    root_delay: 0U,
    root_dispersion: 0U,
    reference_id: 0U,
    reference: { seconds: 0U, fraction: 0U, },
    origin: { seconds: 0U, fraction: 0U, },
    receive: { seconds: 0U, fraction: 0U, },
    transmit,
  }
}

///|
/// A server reply must echo the request's transmit timestamp. A client
/// rejects any other origin so a delayed or spoofed datagram cannot be
/// measured against a newer request.
pub fn Packet::answers(self : Packet, asked : Packet) -> Bool {
  self.mode == Server &&
  self.version == asked.version &&
  self.origin == asked.transmit
}
