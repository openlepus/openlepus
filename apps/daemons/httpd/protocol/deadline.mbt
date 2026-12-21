///|
/// moonhttp reports complete heads. Track just the wire boundaries so a
/// partial frame or a chain of CONTINUATIONs cannot renew its own deadline.
/// Keep only the nine-byte frame header. The codec owns all validation.
struct FrameClock {
  mut header : Bytes
  mut skip : Int32
  mut more : Bool
  mut since : Int64?
}

///|
/// Include the client preface and first head in one budget.
pub fn FrameClock::new(now : Int64) -> FrameClock {
  { header: b"", skip: @http2.preface.length(), more: true, since: Some(now), }
}

///|
pub fn FrameClock::remaining(self : FrameClock, now : Int64) -> Int32? {
  self.since.map(start => (HEAD_MS.to_int64() - (now - start)).max(0L).to_int())
}

///|
pub fn FrameClock::feed(
  self : FrameClock,
  bytes : Bytes,
  now : Int64,
) -> Unit raise {
  // Read readiness and expiration can occur on the same scheduler turn.
  guard self.remaining(now) != Some(0) else { fail("HTTP/2 frame deadline") }
  for offset = 0; offset < bytes.length(); {
    if self.skip > 0 {
      let n = self.skip.min(bytes.length() - offset)
      self.skip -= n
      if self.skip == 0 && !self.more {
        self.since = None
      }
      continue offset + n
    }
    if self.since is None {
      self.since = Some(now)
    }
    let end = (offset + 9 - self.header.length()).min(bytes.length())
    self.header = self.header + bytes[offset:end].to_owned()
    if self.header.length() < 9 {
      return
    }
    let frame = @http2.FrameHeader::decode(self.header)
    self.header = b""
    self.skip = frame.length
    if frame.ftype == @http2.frame_headers ||
      frame.ftype == @http2.frame_continuation {
      self.more = (frame.flags & @http2.flag_end_headers) == 0
    }
    if self.skip == 0 && !self.more {
      self.since = None
    }
    continue end
  }
}
