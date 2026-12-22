///|
/// The Linux archive uses network byte order. Its header holds a scoped
/// version, the 16-byte kernel boot ID, BOOTTIME seconds and the row count.
/// Each row starts with a tag, IPv4 address and remaining whole seconds.
/// Bindings also carry the six-byte MAC, two lengths and the original
/// identifier and hostname. An IEEE CRC-32 covers the entire payload
/// for storage error detection. It does not authenticate the medium.
/// 34-byte header and 4-byte checksum, independent of the record count.
pub const EMPTY_ARCHIVE = 38

///|
/// At most 16 + 1472 + 255 bytes per row.
/// Two simultaneous generations of both scopes fit within 14 MiB.
pub fn Authority::max_archive(self : Authority) -> Int32 {
  EMPTY_ARCHIVE + self.capacity * 1743
}

///|
const BINDING : Byte = 1

///|
const DECLINED : Byte = 2

///|
const HELD : Byte = 3

///|
fn put_row(
  buf : @buffer.Buffer,
  tag : Byte,
  address : UInt32,
  expires_at : UInt64,
  now : UInt64,
) -> Unit raise {
  guard @rules.storable(now, expires_at, max_seconds(tag)) else {
    fail("invalid DHCP lifetime")
  }
  buf.write_byte(tag)
  buf.write_uint_be(address)
  buf.write_uint16_be(@rules.archive_seconds(now, expires_at).to_uint16())
}

///|
fn max_seconds(tag : Byte) -> UInt64 raise {
  match tag {
    BINDING | HELD => 3600UL
    DECLINED => 600UL
    _ => fail("unknown DHCP record")
  }
}

///|
pub fn Authority::encode_archive(
  self : Authority,
  snapshot : @dhcp.Snapshot,
  boot : Bytes,
  now : UInt64,
) -> Bytes raise {
  let rows = snapshot.leases.length() +
    snapshot.conflicts.length() +
    snapshot.holds.length()
  guard snapshot.scope == self.scope &&
    rows <= self.capacity &&
    valid_boot(boot) &&
    now <= 0xffffffff00000000UL else {
    fail("invalid DHCP snapshot")
  }
  let buf = @buffer.Buffer()
  buf.write_bytesview(self.magic)
  buf.write_bytesview(boot)
  buf.write_uint64_be(now)
  buf.write_uint16_be(rows.to_uint16())
  for lease in snapshot.leases {
    put_row(buf, BINDING, lease.address, lease.expires_at, now)
    let id = lease.client_id.unwrap_or(b"")
    let name = lease.hostname.unwrap_or(b"")
    guard id.length() <= 1472 &&
      name.length() <= 255 &&
      lease.chaddr.length() == 6 else {
      fail("invalid DHCP identity")
    }
    buf.write_bytesview(lease.chaddr)
    buf.write_uint16_be(id.length().to_uint16())
    buf.write_byte(name.length().to_byte())
    buf.write_bytesview(id)
    buf.write_bytesview(name)
  }
  for hold in snapshot.conflicts {
    put_row(buf, DECLINED, hold.address, hold.expires_at, now)
  }
  for hold in snapshot.holds {
    put_row(buf, HELD, hold.address, hold.expires_at, now)
  }
  buf.write_uint_be(@crc32.checksum(buf.to_bytes()))
  buf.to_bytes()
}

///|
fn number(bytes : BytesView) -> UInt64 {
  let mut result = 0UL
  for byte in bytes {
    result = (result << 8) | byte.to_uint64()
  }
  result
}

///|
fn optional_bytes(data : BytesView) -> Bytes? {
  if data.is_empty() {
    None
  } else {
    Some(data.to_owned())
  }
}

///|
/// Validate all rows at their original reference instant, even those
/// which have since expired. The engine then advances to the current time
/// and checks the current pool independently of the saved configuration.
pub fn Authority::decode_archive(
  self : Authority,
  bytes : Bytes,
  boot : Bytes,
  now : UInt64,
) -> (@dhcp.Store, Bool) raise {
  guard bytes.length() >= EMPTY_ARCHIVE &&
    @rules.archive_matches(
      bytes[:8].equal_to_bytes(self.magic),
      bytes.length(),
      self.max_archive(),
    ) else {
    fail("unknown DHCP archive")
  }
  let end = bytes.length() - 4
  let data = bytes[:end]
  guard number(bytes[end:]) == @crc32.checksum(data).to_uint64() else {
    fail("damaged DHCP archive")
  }
  let saved_at = number(data[24:32])
  let rows = number(data[32:34]).to_int()
  let same_boot = data[8:24].equal_to_bytes(boot)
  guard rows <= self.capacity &&
    valid_boot(data[8:24]) &&
    valid_boot(boot) &&
    @rules.restore_base(same_boot, saved_at, now) is Some(base) else {
    fail("invalid DHCP checkpoint")
  }
  // No trusted RTC. Retain all time left at the previous checkpoint,
  // less only the time already observed in the new boot. Reopening the
  // worker during this boot never grants a fresh lifetime.
  let mut refresh = !same_boot
  let leases : Array[@dhcp.Lease] = []
  let conflicts : Array[@dhcp.AddressHold] = []
  let holds : Array[@dhcp.AddressHold] = []
  let mut i = 34
  for _ in 0..<rows {
    guard i + 7 <= end else { fail("incomplete DHCP record") }
    let tag = data[i]
    let address = number(data[i + 1:i + 5]).to_uint()
    let remaining = number(data[i + 5:i + 7])
    guard remaining <= max_seconds(tag) else { fail("invalid DHCP lifetime") }
    let expires_at = @rules.restored_deadline(base, remaining)
    if expires_at < now {
      refresh = true
    }
    i += 7
    if tag == BINDING {
      guard i + 9 <= end else { fail("incomplete DHCP identity") }
      let chaddr = data[i:i + 6].to_owned()
      let id_length = number(data[i + 6:i + 8]).to_int()
      let name_length = data[i + 8].to_int()
      i += 9
      let name = i + id_length
      guard id_length <= 1472 && name + name_length <= end else {
        fail("invalid DHCP field length")
      }
      leases.push({
        address,
        expires_at,
        chaddr,
        client_id: optional_bytes(data[i:name]),
        hostname: optional_bytes(data[name:name + name_length]),
      })
      i = name + name_length
    } else if tag == DECLINED {
      conflicts.push({ address, expires_at, })
    } else {
      holds.push({ address, expires_at, })
    }
  }
  let store = self.store()
  guard i == end && store.restore(leases, base, conflicts~, holds~) else {
    fail("invalid DHCP state")
  }
  (store, refresh)
}

///|
pub fn valid_boot(bytes : BytesView) -> Bool {
  bytes.length() == 16 && (bytes[6] & 0xf0) == 0x40 && (bytes[8] & 0xc0) == 0x80
}

///|
pub fn table_changed(previous : @dhcp.Snapshot, next : @dhcp.Snapshot) -> Bool {
  previous.leases != next.leases ||
  previous.conflicts != next.conflicts ||
  previous.holds != next.holds
}
