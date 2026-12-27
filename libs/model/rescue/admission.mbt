///|
/// The HTTP adapter checks explicit write confirmation in headers_ok.
/// Reserve asks it to acquire the single upload buffer.
#derive(Eq, Debug)
pub(all) enum Post {
  Check(english~ : Bool)
  MethodNotAllowed
  Unavailable
  Forbidden
  TooLarge
  Reserve(Operation, Int32)
}

///|
/// A scan uses the parsed path. A write must match the entire request
/// target, including any query. A read-only EFI build can still scan.
pub fn Observation::post(
  self : Observation,
  platform : Platform,
  path : BytesView,
  target : BytesView,
  writable~ : Bool,
  headers_ok~ : Bool,
  size~ : BytesView?,
) -> Post {
  guard platform.block_io() else { return MethodNotAllowed }
  guard !self.stage.busy() else { return Unavailable }
  if self.media == Unverified {
    if path == b"/check"[:] {
      return Check(english=false)
    }
    if path == b"/en/check"[:] {
      return Check(english=true)
    }
  }
  guard writable &&
    self.media.action() is Some(action) &&
    target == action.path()[:] else {
    return MethodNotAllowed
  }
  guard headers_ok else { return Forbidden }
  // Eight decimal digits fit in Int32. Retain the existing width limit.
  guard size is Some(digits) && digits.length() <= 8 else { return TooLarge }
  let mut length = 0
  for byte in digits {
    let n = byte.to_int() - b'0'.to_int()
    guard n >= 0 && n <= 9 else { return TooLarge }
    length = length * 10 + n
  }
  if upload_fits(length) {
    Reserve(action, length)
  } else {
    TooLarge
  }
}

///|
/// The signed header and one sector per payload must fit in one slot.
fn upload_fits(
  length : Int32,
) -> Bool where {
  proof_ensure: result => result == (length >= 1792 && length <= 50331648),
} {
  length >= SIGNED_HEADER_BYTES + 2 * SECTOR_BYTES &&
  length <= MAX_PACKAGE_BYTES
}
