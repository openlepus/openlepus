///|
#borrow(size)
extern "C" fn check_descriptor(fd : Int32, size : FixedArray[UInt64]) -> Int32 = "openlepus_media_probe_check"

///|
#borrow(buffer)
extern "C" fn read_at(
  fd : Int32,
  buffer : FixedArray[Byte],
  size : Int32,
  offset : Int64,
) -> Int32 = "openlepus_media_probe_read"

///|
/// Inspect a borrowed read-only descriptor for the supported virt-a64 disk.
/// The caller owns discovery, authorization and descriptor lifetime. The
/// interactive flag checks installation receipts and grants no permissions.
/// Results are observations, never permission to write; concurrent changes
/// require a fresh check by the operation that would modify the disk.
pub async fn inspect(
  fd : Int32,
  interactive~ : Bool = false,
  full~ : Bool = false,
) -> @rescue.Media {
  classify(Borrowed(fd), interactive~, full~)
}

///|
priv enum Source {
  Borrowed(Int32)
  Installed(@fs.File)
}

///|
#borrow(fd, size)
extern "C" fn check_file(fd : @types.Fd, size : FixedArray[UInt64]) -> Int32 = "openlepus_media_probe_check"

///|
async fn classify(
  source : Source,
  interactive~ : Bool,
  full~ : Bool,
) -> @rescue.Media {
  let size = @rescue.DIRECT_SECTORS.to_int64() * @rescue.SECTOR_BYTES.to_int64()
  let actual : FixedArray[UInt64] = [0UL]
  let checked = match source {
    Borrowed(fd) => check_descriptor(fd, actual)
    Installed(disk) => check_file(disk.fd(), actual)
  }
  match checked {
    1 => if actual[0] != size.reinterpret_as_uint64() { return Unsupported }
    0 => return Unsupported
    _ => return Unreadable
  }
  let probe = @rescue.MediaProbe::new(interactive~, full~)
  let buffer = FixedArray::make(@rescue.BLOCK_BYTES, b'\x00')
  for ;; {
    match probe.action() {
      ReadSector(lba) => {
        let offset = lba.to_int64() * @rescue.SECTOR_BYTES.to_int64()
        let bytes = match source {
          Installed(disk) =>
            Some(disk.at(offset).read_exactly(@rescue.SECTOR_BYTES))
          Borrowed(fd) =>
            if read_at(fd, buffer, @rescue.SECTOR_BYTES, offset) == 0 {
              Some(Bytes::from_array(buffer[:@rescue.SECTOR_BYTES]))
            } else {
              None
            }
        }
        probe.sector(lba, bytes)
      }
      ScanBlank => {
        guard source is Borrowed(fd) else { return Unverified }
        let mut offset = 0L
        let mut result : Bool? = Some(true)
        while offset < size {
          let count = (size - offset).min(buffer.length().to_int64()).to_int()
          if read_at(fd, buffer, count, offset) != 0 {
            result = None
            break
          }
          if buffer[:count].iter().any(byte => byte != 0) {
            result = Some(false)
            break
          }
          offset += count.to_int64()
          @async.pause()
        }
        probe.blank(result)
      }
      Done(result) => return result
    }
  }
  Unreadable
}
