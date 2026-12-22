///|
/// No pipelining. A short upload raises instead of terminating a successful
/// read. Reaching the advertised length acts as EOF for the firmware reader.
priv struct Body {
  stream : @raw_fd.RawFdStream
  controller : @io.BinaryReaderController
  mut left : Int32
}

///|
impl @io.BinaryReaderImpl for Body with fn name(_) {
  "management body"
}

///|
impl @io.BinaryReaderImpl for Body with fn get_controller(self) {
  self.controller
}

///|
impl @io.BinaryReaderImpl for Body with fn raw_read_impl(
  self,
  buf,
  offset~,
  max_len~,
) {
  if self.left == 0 {
    return 0
  }
  let n = self.stream.read_into(
    buf.mut_view(start=offset, end=offset + self.left.min(max_len)),
  )
  guard n > 0 else { fail("short management body") }
  self.left -= n
  n
}

///|
impl @io.BinaryReader for Body
