///|
/// One request per local stream. No user-supplied header names, credentials,
/// disk paths or arbitrary operation IDs cross the request boundary.
#derive(Eq, Debug)
pub(all) enum Kind {
  Read
  Change
  Observe
  Poll
}

///|
#derive(Eq, Debug)
pub(all) struct Call {
  kind : Kind
  target : String
  address : String
  host : String
  origin : String
  mime : String
  gzip : Bool
  english : Bool
  length : Int32
}

///|
#derive(Eq, Debug)
pub(all) struct Answer {
  gzip : Bool
  status : Int32
  length : Int32
  mime : String
  lang : String
  code : String
  params : String
  operation : String
}

///|
pub fn Answer::new(
  status : Int32,
  length : Int32,
  gzip~ : Bool = false,
  mime~ : String = "",
  lang~ : String = "",
  code~ : String = "",
  params~ : String = "",
  operation~ : String = "",
) -> Answer {
  { gzip, status, length, mime, lang, code, params, operation, }
}

///|
pub const PREFIX = 8

///|
const MAX_METADATA = 33792

///|
fn packet(tag : Byte, value : Int32, fields : Array[String]) -> Bytes {
  let buf = @buffer.Buffer()
  buf.write_int_be(value)
  for field in fields {
    let text = @utf8.encode(field)
    buf.write_int_be(text.length())
    buf.write_bytesview(text)
  }
  let prefix = @buffer.Buffer()
  prefix.write_bytesview(b"OL\x01")
  prefix.write_byte(tag)
  prefix.write_int_be(buf.length())
  prefix.to_bytes() + buf.to_bytes()
}

///|
pub fn packet_size(prefix : BytesView) -> Int32 raise {
  guard prefix is [0x4f, 0x4c, 1, _, i32be(n)] && n >= 4 && n <= MAX_METADATA else {
    fail("invalid local message header")
  }
  n
}

///|
fn unpack(data : Bytes, count : Int32) -> (Byte, Int32, Array[String]) raise {
  guard data.length() >= PREFIX &&
    data.length() == PREFIX + packet_size(data[:PREFIX]) &&
    data is [_, _, _, tag, _, _, _, _, i32be(value), ..] else {
    fail("incomplete local message")
  }
  let mut pos = PREFIX + 4
  let fields = []
  for _ in 0..<count {
    guard data[pos:] is [i32be(n), ..] && n >= 0 && n <= data.length() - pos - 4 else {
      fail("invalid field size")
    }
    pos += 4
    let text = @utf8.decode(data[pos:pos + n])
    guard !text.contains("\r") &&
      !text.contains("\n") &&
      !text.contains("\u0000") else {
      fail("invalid local field")
    }
    fields.push(text)
    pos += n
  }
  guard pos == data.length() else { fail("extra local fields") }
  (tag, value, fields)
}

///|
pub fn Call::encode(self : Call) -> Bytes {
  let op : Byte = match self.kind {
    Read => if self.gzip { 7 } else { 1 }
    Change => 2
    Observe => 5
    Poll => 6
  }
  packet(op, self.length, [
    self.target,
    self.address,
    self.host,
    self.origin,
    self.mime,
    if self.english {
      "en"
    } else {
      "zh"
    },
  ])
}

///|
pub fn Call::decode(data : Bytes) -> Call raise {
  let (tag, length, fields) = unpack(data, 6)
  let kind = match tag {
    1 | 7 => Kind::Read
    2 => Change
    5 => Observe
    6 => Poll
    _ => fail("unknown management operation")
  }
  guard fields is [target, address, host, origin, mime, lang] &&
    target.has_prefix("/") &&
    !host.is_empty() &&
    !address.is_empty() &&
    (lang == "en" || lang == "zh") &&
    (
      !(kind is (Observe | Poll)) ||
      (target == @model.EVENTS_PATH && length > 0 && length <= MAX_SELECTION)
    ) &&
    (kind != Change || target != @model.EVENTS_PATH) &&
    length >= 0 &&
    @http.body_error(
      length,
      install=target == @model.AdminAction::System(Install).path(),
      get=kind is Read,
    )
    is None else {
    fail("invalid management call")
  }
  {
    gzip: tag == 7,
    kind,
    target,
    address,
    host,
    origin,
    mime,
    english: lang == "en",
    length,
  }
}

///|
pub fn Answer::encode(self : Answer) -> Bytes {
  packet(if self.gzip { 8 } else { 4 }, self.length, [
    self.status.to_string(),
    self.mime,
    self.lang,
    self.code,
    self.params,
    self.operation,
  ])
}

///|
pub fn Answer::decode(data : Bytes, events~ : Bool = false) -> Answer raise {
  let (tag, length, fields) = unpack(data, 6)
  let gzip = tag == 8
  guard (tag == 4 || (gzip && !events)) &&
    fields is [codepoint, mime, lang, code, params, operation] &&
    length >= 0 &&
    length <= 48 * 1024 * 1024 else {
    fail("invalid management reply")
  }
  let status = @string.parse_int(codepoint)
  guard (!gzip || status == 200) &&
    status.to_string() == codepoint &&
    fields.iter().all(field => field.iter().all(c => c >= ' ' && c <= '~')) &&
    (
      (
        events &&
        status == 200 &&
        length == 0 &&
        mime == EVENT_STREAM &&
        [lang, code, params, operation].iter().all(v => v.is_empty())
      ) ||
      (
        status
        is (200 | 202 | 400 | 403 | 404 | 405 | 409 | 413 | 422 | 500 | 503) &&
        length > 0
      )
    ) else {
    fail("invalid response status")
  }
  { gzip, status, length, mime, lang, code, params, operation, }
}

///|
pub fn Call::upload(self : Call) -> Bool {
  self.kind is Change &&
  self.length > 0 &&
  self.target == @model.AdminAction::System(Install).path()
}
