///|
priv suberror DumpError {
  Invalid(String)
}

///|
/// A bounded transaction consumes datagrams supplied by an I/O adapter. Sender
/// and truncation are verified before decoding. Deadlines belong to the adapter.
pub struct Dump {
  tracker : @tracker.Dump
  mut bytes : Int32
  mut datagrams : Int32
  mut messages : Int32
  mut failed : Bool
}

///|
pub fn Dump::new(sequence : UInt32, kind : @route.ObjectKind) -> Dump {
  {
    tracker: @tracker.Dump::new(sequence, kind),
    bytes: 0,
    datagrams: 0,
    messages: 0,
    failed: false,
  }
}

///|
pub fn Dump::accept(
  self : Dump,
  data : Bytes,
  kernel~ : Bool,
  truncated~ : Bool,
) -> Unit raise {
  guard !self.failed else { fail("dump already failed") }
  // Mark failed before any fallible decoding; partial results cannot escape.
  self.failed = true
  guard kernel && !truncated && !data.is_empty() && data.length() <= 65536 else {
    raise Invalid("invalid datagram")
  }
  guard self.datagrams < 128 && self.bytes <= 1048576 - data.length() else {
    raise Invalid("dump byte budget exceeded")
  }
  self.bytes += data.length()
  self.datagrams += 1
  let decoded = @wire.decode(data)
  guard decoded.length() <= 4096 - self.messages else {
    raise Invalid("dump message budget exceeded")
  }
  self.messages += decoded.length()
  for message in decoded {
    ignore(self.tracker.accept(message))
  }
  self.failed = false
}

///|
pub fn Dump::result(self : Dump) -> Array[@route.Event] raise {
  guard !self.failed else { raise Invalid("dump failed") }
  self.tracker.result()
}

///|
pub fn Dump::status(self : Dump) -> @tracker.DumpStatus {
  self.tracker.status()
}
