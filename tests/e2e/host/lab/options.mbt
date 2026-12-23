///|
pub fn dhcp_options(raw : Bytes) -> Map[Int32, Bytes] raise {
  guard raw.length() >= 240 else { fail("short DHCP header") }
  let fields : Map[Int32, Bytes] = Map([])
  fn parse(data : BytesView) -> Unit raise {
    let mut i = 0
    while i < data.length() {
      let code = data[i].to_int()
      i += 1
      if code == 255 {
        return
      }
      if code == 0 {
        continue
      }
      guard i < data.length() else { fail("missing option length") }
      let n = data[i].to_int()
      i += 1
      guard i + n <= data.length() else { fail("invalid option length") }
      fields[code] = join_bytes([
        fields.get(code).unwrap_or(b""),
        data[i:i + n].to_owned(),
      ])
      i += n
    }
    fail("missing DHCP end")
  }
  parse(raw[240:])
  if fields.get(52) is Some(bits) && bits.length() > 0 {
    if (bits[0] & 1) != 0 {
      parse(raw[108:236])
    }
    if (bits[0] & 2) != 0 {
      parse(raw[44:108])
    }
  }
  fields
}
