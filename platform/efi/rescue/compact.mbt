///|
#borrow(out)
extern "C" fn media_digest(
  lba : Int32,
  count : Int32,
  out : FixedArray[Byte],
) -> Int32 = "media_digest"

///|
/// Exact 240 MiB Compact image produced by r3_partitions. Include the
/// protective MBR, both GPT headers and both complete entry arrays. A card
/// may be larger, but moving the backup GPT changes the approved layout.
fn compact_probe() -> @rescue.Media {
  let digest = FixedArray::make(32, b'\x00')
  for
    (lba, count, expected) in [
      (
        0, 34, b"\x0a\x2a\xa3\x79\x38\x75\xd3\x56\xe7\x05\xf5\x4a\xa9\x39\xd9\xfd\x0e\xac\x5b\xd7\xce\xb0\xca\xa8\xa0\x62\xbd\xde\x39\x59\x87\x12",
      ),
      (
        491487, 33, b"\xe0\x22\x0a\x8c\x0c\x71\x3a\x8b\xe1\x99\x58\x68\x02\x5a\x0e\xd0\xa2\x77\x1a\x5a\x22\x95\xac\xce\x30\x84\x05\xb4\x30\x8a\xce\xee",
      ),
    ] {
    guard media_digest(lba, count, digest) == 0 else { return Unreadable }
    guard Bytes::from_array(digest[:]) == expected else { return Unsupported }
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
