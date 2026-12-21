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
  version.revision += 1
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

///|
/// Management and forwarding share the switch lock. The fixed lab wire
/// format is big endian. Each of five rows reserves eight tagged VIDs.
let state : FixedArray[Byte] = FixedArray::make(964, b'\x00')

///|
let edit : FixedArray[Byte] = FixedArray::make(24, b'\x00')

///|
priv struct Generation {
  mut revision : Int32
}

///|
let version : Generation = { revision: 1, }

///|
fn put(offset : Int32, value : Int32) -> Unit {
  state[offset] = (value >> 8).to_byte()
  state[offset + 1] = value.to_byte()
}

///|
pub fn management_buffer(write : Int32) -> FixedArray[Byte] {
  if write == 1 {
    edit
  } else {
    state
  }
}

///|
pub fn snapshot(now : Int64) -> Unit {
  put(0, version.revision >> 16)
  put(2, version.revision)
  for i in 0..<5 {
    let p = bridge.ports[i]
    let row = 4 + i * 64
    put(
      row,
      (if p.trunk { 1 } else { 0 }) +
      (if p.enabled { 2 } else { 0 }) +
      (if p.isolated { 4 } else { 0 }),
    )
    put(row + 2, p.pvid)
    let mut pos = row + 4
    for vid in 1..<4095 {
      if vid != p.pvid &&
        (bridge.members[vid].to_int() & (1 << i)) != 0 &&
        pos < row + 20 {
        put(pos, vid)
        pos += 2
      }
    }
    while pos < row + 24 {
      put(pos, 0)
      pos += 2
    }
    for f in 0..<5 {
      let value = count(i + 1, f)
      for b in 0..<8 {
        state[row + 24 + 8 * f + b] = (value >> ((7 - b) * 8))
          .to_int()
          .to_byte()
      }
    }
  }
  for i in 0..<64 {
    let row = 324 + i * 10
    if bridge.port[i] == 0 || now - bridge.seen[i] >= bridge.expiry {
      for j in 0..<10 {
        state[row + j] = b'\x00'
      }
    } else {
      put(row, bridge.port[i])
      put(row + 2, bridge.vid[i])
      for j in 0..<6 {
        state[row + 4 + j] = (bridge.mac[i] >> ((5 - j) * 8)).to_int().to_byte()
      }
    }
  }
}

///|
pub fn apply_port() -> Int32 {
  let revision = (word(edit, 0) << 16) | word(edit, 2)
  guard revision == version.revision else { return 409 }
  let port = edit[4].to_int()
  let flags = edit[5].to_int()
  let native = word(edit, 6)
  let mut n = 0
  for i in 0..<8 {
    let id = word(edit, 8 + 2 * i)
    if id == 0 {
      continue
    }
    guard n == i else { return 400 }
    for j in 0..<i {
      if word(edit, 8 + 2 * j) == id {
        return 400
      }
    }
    n += 1
  }
  guard flags <= 7 && ((flags & 1) != 0 || n == 0) else { return 400 }
  let ids = FixedArray::make(n, 0)
  for i in 0..<n {
    ids[i] = word(edit, 8 + 2 * i)
  }
  let mode : Mode = if (flags & 1) == 0 {
    Access(native)
  } else {
    Trunk(native, ids)
  }
  guard bridge.configure(
    port,
    mode,
    enabled=(flags & 2) != 0,
    isolated=(flags & 4) != 0,
  ) else {
    return 400
  }
  version.revision += 1
  200
}
