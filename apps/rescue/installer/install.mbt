///|
extern "C" fn media_open() -> Int32 = "media_open"

///|
extern "C" fn media_close() -> Unit = "media_close"

///|
#borrow(buf)
extern "C" fn sector(lba : Int32, buf : FixedArray[Byte]) -> Int32 = "media_sector"

///|
#borrow(buf)
extern "C" fn copy(
  offset : Int32,
  buf : FixedArray[Byte],
  size : Int32,
) -> Int32 = "stage_copy"

///|
#borrow(buf)
extern "C" fn hash(
  offset : Int32,
  size : Int32,
  buf : FixedArray[Byte],
) -> Int32 = "stage_hash"

///|
extern "C" fn prepare(mode : Int32) -> Int32 = "media_prepare"

///|
extern "C" fn store(part : Int32, lba : Int32, size : Int32) -> Int32 = "media_store"

///|
fn digest(start : Int32, size : Int32) -> Bytes {
  let tmp = FixedArray::make(32, b'\x00')
  guard hash(start, size, tmp) == 0 else { return b"" }
  Bytes::from_array(tmp[:])
}

///|
fn verify(length : Int32) -> Bool {
  guard length >= 1792 && length <= 48 * 1024 * 1024 else { return false }
  let raw = FixedArray::make(770, b'\x00')
  guard copy(0, raw, 770) == 0 && raw[768] == 0x4d && raw[769] == 0x5a else {
    return false
  }
  let header = Bytes::from_array(raw[256:768])
  guard @rescue.Bundle::parse(header, length) is Some(layout) else {
    return false
  }
  let key = @proton_rsa.PublicKey::parse(trust_anchor) catch {
    _ => return false
  }
  guard @proton_rsa.verify_pkcs1_sha256(
    key,
    digest(256, length - 256),
    Bytes::from_array(raw[:256]),
  ) else {
    return false
  }
  digest(768, layout.kernel)[:] == header[32:64] &&
  digest(layout.archive_offset, layout.archive)[:] == header[64:96]
}

///|
/// Caller supplies the explicitly authorized operation, never disk offsets.
/// 1 provisions an empty lab board, 2 repairs only its inactive slot.
/// Result codes distinguish rejection before writing from an I/O failure.
pub fn apply(
  length : Int32,
  action : Int32,
  verified~ : () -> Bool = () => true,
) -> Int32 {
  guard action == 1 || action == 2 else { return 1 }
  guard verify(length) else { return 2 }
  guard media_open() == 1 else { return 3 }
  defer media_close()
  let size = length - 256
  if action == 1 {
    guard prepare(1) == 0 else { return 4 }
    guard verified() else { return 5 }
    // Receipt, private provisioning and filesystems, A, layout, then activation.
    guard store(1, 11, 512) == 0 &&
      store(2, 128, 65536) == 0 &&
      store(3, 2048, 48 * 1024 * 1024) == 0 &&
      store(4, 100352, size) == 0 &&
      store(5, 10, 512) == 0 &&
      store(6, 0, 512) == 0 &&
      store(7, 8, 512) == 0 else {
      return 5
    }
  } else {
    let next = repair_target()
    guard next != 0 else { return 4 }
    guard prepare(2) == 0 else { return 4 }
    guard verified() else { return 5 }
    guard store(4, next, size) == 0 &&
      store(if next == 100352 { 7 } else { 8 }, 9, 512) == 0 else {
      return 5
    }
  }
  0
}

///|
fn repair_target() -> Int32 {
  let buf = FixedArray::make(512, b'\x00')
  guard sector(0, buf) == 0 else { return 0 }
  let mbr = Bytes::from_array(buf[:])
  guard sector(10, buf) == 0 &&
    @rescue.supported(mbr, Bytes::from_array(buf[:])) &&
    sector(9, buf) == 0 &&
    Bytes::from_array(buf[:]) == Bytes::make(512, 0) &&
    sector(8, buf) == 0 else {
    return 0
  }
  let tag = Bytes::from_array(buf[:4])
  let next = if tag == b"AOK!" {
    198656
  } else if tag == b"BOK!" {
    100352
  } else {
    return 0
  }
  next
}
