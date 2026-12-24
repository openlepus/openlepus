///|
pub fn dns_record(kind : Int32, data : Bytes, ttl~ : Int32 = 60) -> Bytes {
  @lab.join_bytes([
    b"\xc0\x0c",
    @lab.word(kind),
    b"\x00\x01",
    @lab.join_bytes([@lab.word(ttl >> 16), @lab.word(ttl)]),
    @lab.word(data.length()),
    data,
  ])
}

///|
pub fn dns_opt(size : Int32, version~ : Byte = 0, code~ : Byte = 0) -> Bytes {
  @lab.join_bytes([
    b"\x00\x00\x29",
    @lab.word(size),
    Bytes::from_array([code, version]),
    Bytes::make(4, 0),
  ])
}

///|
pub fn dns_answer(
  q : Bytes,
  record~ : Bytes = b"",
  authority~ : Bytes = b"",
  extra~ : Bytes = b"",
  code~ : Int32 = 0,
  tc~ : Bool = false,
  aa~ : Bool = false,
  ra~ : Bool = true,
) -> Bytes {
  let mut end = 12
  while q[end] != 0 {
    end += 1 + q[end].to_int()
  }
  fn count(data : Bytes) {
    @lab.word(if data.is_empty() { 0 } else { 1 })
  }
  @lab.join_bytes([
    q[:2].to_owned(),
    @lab.word(
      0x8100 +
      (if aa { 1024 } else { 0 }) +
      (if ra { 128 } else { 0 }) +
      code +
      (if tc { 512 } else { 0 }),
    ),
    b"\x00\x01",
    count(record),
    count(authority),
    count(extra),
    q[12:end + 5].to_owned(),
    record,
    authority,
    extra,
  ])
}
