///|
#borrow(out)
extern "C" fn media_digest(
  lba : Int32,
  count : Int32,
  out : FixedArray[Byte],
) -> Int32 = "media_digest"

///|
/// Exact Compact image for a nominal 256MB card. Include the
/// protective MBR, both GPT headers and both complete entry arrays. A card
/// may be larger, but moving the backup GPT changes the approved layout.
fn compact_probe() -> @rescue.Media {
  let digest = FixedArray::make(32, b'\x00')
  let regions = if DUAL {
    [
      (
        0, 34, b"\x39\x38\xcb\xc7\x9f\x0b\xc4\x3a\xfa\x0f\x60\x74\xe6\x1b\x7b\x95\x9a\x1c\x7f\xea\x97\xe0\xbf\xb4\x55\x01\xff\x2c\x62\x52\x3d\x21",
      ),
      (
        491487, 33, b"\x36\xe7\x76\x72\x07\x9f\x02\x8c\xb0\x50\x6f\x54\x37\x4d\xdc\x37\xbc\xc1\x29\xae\x68\x83\x08\x6e\x80\x70\x57\x8e\xa0\x31\xe4\x0a",
      ),
    ]
  } else {
    [
      (
        0, 34, b"\x0a\x2a\xa3\x79\x38\x75\xd3\x56\xe7\x05\xf5\x4a\xa9\x39\xd9\xfd\x0e\xac\x5b\xd7\xce\xb0\xca\xa8\xa0\x62\xbd\xde\x39\x59\x87\x12",
      ),
      (
        491487, 33, b"\xe0\x22\x0a\x8c\x0c\x71\x3a\x8b\xe1\x99\x58\x68\x02\x5a\x0e\xd0\xa2\x77\x1a\x5a\x22\x95\xac\xce\x30\x84\x05\xb4\x30\x8a\xce\xee",
      ),
    ]
  }
  for (lba, count, expected) in regions {
    guard media_digest(lba, count, digest) == 0 else { return Unreadable }
    guard Bytes::from_array(digest[:]) == expected else { return Unsupported }
  }
  if DUAL {
    guard compact_pair() is Some((a, b)) else { return Unavailable }
    if a.state == Pending || b.state == Pending {
      return Unavailable
    }
    let (baseline, _) = @rescue.compact_baseline(a, b)
    return match baseline {
      Fresh => Incomplete
      Active(_) => Recognized
      Invalid => Unavailable
    }
  }
  let data = FixedArray::make(512, b'\x00')
  guard sector(90112, data) == 0 else { return Unreadable }
  if Bytes::from_array(data[:8]) == b"OLR3SD01" {
    return Incomplete
  }
  guard sector(131072, data) == 0 else { return Unreadable }
  if Bytes::from_array(data[:4]) != b"\xd0\x0d\xfe\xed" {
    return Incomplete
  }
  guard sector(229376, data) == 0 else { return Unreadable }
  if Bytes::from_array(data[:4]) == b"hsqs" {
    Recognized
  } else {
    Damaged
  }
}

///|
fn read_record(lba : Int32) -> Bytes {
  let buf = FixedArray::make(512, b'\x00')
  if sector(lba, buf) == 0 {
    Bytes::from_array(buf[:])
  } else {
    b""
  }
}

///|
fn compact_record(slot : @rescue.CompactSlot) -> @rescue.CompactRecord? {
  let base = slot.receipt_sector()
  let out = FixedArray::make(32, b'\x00')
  guard media_digest(base, 1, out) == 0 else { return None }
  slot.decode(
    read_record(base),
    read_record(base + 1),
    Bytes::from_array(out[:]),
  )
}

///|
fn compact_pair() -> (@rescue.CompactRecord, @rescue.CompactRecord)? {
  guard compact_record(A) is Some(a) && compact_record(B) is Some(b) else {
    return None
  }
  Some((a, b))
}
