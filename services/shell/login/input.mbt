///|
/// Result of feeding one byte of hidden login input. Overflow is remembered
/// until submission or cancellation, so a truncated secret is never accepted.
pub(all) enum InputResult {
  Pending
  Submitted(Bytes)
  Cancelled
  Invalid
}

///|
/// Bounded hidden input. The caller controls echo and must discard its input
/// buffers after processing. This object never authenticates the input.
pub struct Input {
  bytes : Array[Byte]
  mut invalid : Bool
  mut skip_lf : Bool
}

///|
pub fn Input::new() -> Input {
  { bytes: [], invalid: false, skip_lf: false, }
}

///|
fn Input::clear(self : Input) -> Unit {
  for i in 0..<self.bytes.length() {
    self.bytes[i] = b'\x00'
  }
  self.bytes.clear()
  self.invalid = false
}

///|
/// Accept printable ASCII only, with backspace, Enter and Ctrl-C/Ctrl-D.
/// The limit is independent of the credential verification policy.
pub fn Input::feed(self : Input, byte : Byte) -> InputResult {
  if self.skip_lf {
    self.skip_lf = false
    if byte == b'\n' {
      return Pending
    }
  }
  match byte {
    b'\x03' | b'\x04' => {
      self.clear()
      Cancelled
    }
    b'\r' | b'\n' => {
      self.skip_lf = byte == b'\r'
      if self.invalid || self.bytes.is_empty() {
        self.clear()
        Invalid
      } else {
        let value = Bytes::from_array(self.bytes[:])
        self.clear()
        Submitted(value)
      }
    }
    b'\x08' | b'\x7f' => {
      if !self.invalid && !self.bytes.is_empty() {
        let index = self.bytes.length() - 1
        self.bytes[index] = b'\x00'
        ignore(self.bytes.pop())
      }
      Pending
    }
    _ if byte >= b' ' && byte <= b'~' => {
      if self.bytes.length() >= 128 {
        self.invalid = true
      } else if !self.invalid {
        self.bytes.push(byte)
      }
      Pending
    }
    _ => {
      self.invalid = true
      Pending
    }
  }
}
