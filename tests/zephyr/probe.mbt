///|
pub fn probe(seed : Int32) -> Int32 {
  let size = 1 + (seed & 255)
  let words = FixedArray::make(size, seed)
  words[size - 1] = seed + size
  words[0] + words[size - 1]
}

///|
/// Short expiry for the QEMU lab.
let bridge : Switch = Switch::new(expiry_ms=3000L)

///|
let incoming : FixedArray[Byte] = FixedArray::make(1518, b'\x00')

///|
let outgoing : FixedArray[Byte] = FixedArray::make(1518, b'\x00')

///|
priv struct Pending {
  mut plan : Plan
}

///|
let current : Pending = { plan: blocked, }

///|
/// The adapter retains both buffers for the lifetime of the guest.
pub fn frame_buffer(output : Int32) -> FixedArray[Byte] {
  if output == 0 {
    incoming
  } else {
    outgoing
  }
}

///|
pub fn egress(port : Int32, length : Int32, now : Int64) -> Int32 {
  current.plan = bridge.receive(port, incoming, length, now)
  current.plan.mask
}

///|
pub fn emit_frame(port : Int32) -> Int32 {
  current.plan.render(port, incoming, outgoing)
}

///|
/// UART fixture profiles, applied between frames.
pub fn profile(command : Int32) -> Bool {
  match command.to_byte() {
    b'V' =>
      bridge.configure(1, Access(10), enabled=true, isolated=false) &&
      bridge.configure(2, Access(10), enabled=true, isolated=false) &&
      bridge.configure(3, Access(20), enabled=true, isolated=false) &&
      bridge.configure(4, Trunk(10, [20]), enabled=true, isolated=false) &&
      bridge.configure(5, Trunk(0, [10, 20]), enabled=true, isolated=false)
    b'I' =>
      bridge.configure(1, Access(10), enabled=true, isolated=true) &&
      bridge.configure(2, Access(10), enabled=true, isolated=true)
    b'D' | b'E' => bridge.set_enabled(2, command.to_byte() == b'E')
    _ => false
  }
}

///|
pub fn count(port : Int32, field : Int32) -> Int64 {
  let (rx, tx) = bridge.counts(port)
  let (received, sent, drops) = bridge.traffic(port)
  match field {
    0 => rx
    1 => tx
    2 => received
    3 => sent
    _ => drops
  }
}
