///|
/// Fixed lab record, network byte order. Two independent erase blocks
/// hold one record each. The last word is programmed only after readback.
/// 0..7 magic/version and generation, 8..107 five 20-byte rows,
/// 108..111 CRC-32/ISO-HDLC, 112..115 commit marker.
priv struct Settings {
  flags : Int32
  mode : Mode
}

///|
fn store16(data : FixedArray[Byte], at : Int32, n : Int32) -> Unit {
  data[at] = (n >> 8).to_byte()
  data[at + 1] = n.to_byte()
}

///|
fn store32(data : FixedArray[Byte], at : Int32, n : Int32) -> Unit {
  store16(data, at, n >> 16)
  store16(data, at + 2, n)
}

///|
fn load32(data : FixedArray[Byte], at : Int32) -> Int32 {
  (word(data, at) << 16) | word(data, at + 2)
}

///|
fn checksum(data : FixedArray[Byte], length : Int32) -> Int32 {
  let mut crc = 0xffffffffU
  for i in 0..<length {
    crc = crc ^ data[i].to_uint()
    for _ in 0..<8 {
      crc = (crc >> 1) ^ (if (crc & 1U) != 0U { 0xedb88320U } else { 0U })
    }
  }
  (crc ^ 0xffffffffU).reinterpret_as_int()
}

///|
/// Decode a complete row before changing any port. The same rules apply
/// to Web edits and flash recovery.
fn settings(data : FixedArray[Byte], at : Int32) -> Settings? {
  let flags = word(data, at)
  let pvid = word(data, at + 2)
  guard flags <= 7 && pvid < 4095 else { return None }
  let mut n = 0
  for i in 0..<8 {
    let id = word(data, at + 4 + 2 * i)
    if id == 0 {
      continue
    }
    guard id < 4095 && id != pvid && n == i else { return None }
    for j in 0..<i {
      if word(data, at + 4 + 2 * j) == id {
        return None
      }
    }
    n += 1
  }
  guard ((flags & 1) != 0 || n == 0) && (n != 0 || pvid != 0) else {
    return None
  }
  let ids = FixedArray::make(n, 0)
  for i in 0..<n {
    ids[i] = word(data, at + 4 + 2 * i)
  }
  let mode : Mode = if (flags & 1) == 0 {
    Access(pvid)
  } else {
    Trunk(pvid, ids)
  }
  Some({ flags, mode, })
}

///|
/// Return zero for an erased, incomplete, corrupt or unsupported image.
pub fn record_generation(data : FixedArray[Byte]) -> Int32 {
  guard data.length() == 116 &&
    load32(data, 0) == 0x4f4c5301 &&
    load32(data, 112) == 0x53415645 &&
    load32(data, 108) == checksum(data, 108) else {
    return 0
  }
  let generation = load32(data, 4)
  guard generation > 0 else { return 0 }
  for i in 0..<5 {
    if settings(data, 8 + i * 20) is None {
      return 0
    }
  }
  generation
}

///|
/// Return an empty image if a port exceeds the eight-tag lab format.
pub fn Switch::record(self : Switch, generation : Int32) -> FixedArray[Byte] {
  let data = FixedArray::make(116, b'\x00')
  store32(data, 0, 0x4f4c5301)
  store32(data, 4, generation)
  for i in 0..<5 {
    let row = 8 + i * 20
    let p = self.ports[i]
    store16(
      data,
      row,
      (if p.trunk { 1 } else { 0 }) +
      (if p.enabled { 2 } else { 0 }) +
      (if p.isolated { 4 } else { 0 }),
    )
    store16(data, row + 2, p.pvid)
    let mut pos = row + 4
    for id in 1..<4095 {
      if id != p.pvid && (self.members[id].to_int() & (1 << i)) != 0 {
        if pos >= row + 20 {
          return FixedArray::make(0, b'\x00')
        }
        store16(data, pos, id)
        pos += 2
      }
    }
  }
  store32(data, 108, checksum(data, 108))
  store32(data, 112, 0x53415645)
  data
}

///|
/// Restore intent, flush learned addresses, and preserve runtime counters.
pub fn Switch::restore(self : Switch, data : FixedArray[Byte]) -> Bool {
  guard record_generation(data) > 0 else { return false }
  for i in 0..<5 {
    guard settings(data, 8 + i * 20) is Some(s) else { return false }
    guard self.configure(
      i + 1,
      s.mode,
      enabled=(s.flags & 2) != 0,
      isolated=(s.flags & 4) != 0,
    ) else {
      return false
    }
  }
  true
}
