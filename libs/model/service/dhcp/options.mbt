///|
/// RFC 3396 §§5–7. Append fragments in options, file, sname order before
/// interpreting a value. Each field has its own end marker and boundary.
fn collect_options(
  fields : FixedArray[Array[Byte]?],
  data : BytesView,
  overloaded~ : Bool,
  reply~ : Bool = false,
) -> Bool {
  let mut i = 0
  while i < data.length() {
    let code = data[i].to_int()
    i += 1
    match code {
      0 => continue
      255 => {
        if overloaded {
          for byte in data[i:] {
            guard byte == 0 else { return false }
          }
        }
        return true
      }
      52 if overloaded => return false
      _ => ()
    }
    guard i < data.length() else { return false }
    let end = i + 1 + data[i].to_int()
    guard end <= data.length() else { return false }
    let keep = match code {
      12 | 50 | 51 | 52 | 53 | 54 | 55 | 57 | 61 => true
      1 | 3 | 6 | 42 | 58 | 59 => reply
      _ => false
    }
    if keep {
      let value = match fields[code] {
        Some(value) => value
        None => {
          let bytes = []
          fields[code] = Some(bytes)
          bytes
        }
      }
      for byte in data[i + 1:end] {
        value.push(byte)
      }
    }
    i = end
  }
  false
}

///|
fn word(a : Byte, b : Byte, c : Byte, d : Byte) -> UInt32 {
  (a.to_uint() << 24) | (b.to_uint() << 16) | (c.to_uint() << 8) | d.to_uint()
}

///|
/// All supported options have at least one byte. A missing fixed-width
/// option is distinct from a supplied option with an invalid length.
fn option_word(bytes : Array[Byte]?) -> UInt32? {
  match bytes {
    Some([a, b, c, d]) => Some(word(a, b, c, d))
    _ => None
  }
}

///|
/// Reserve the largest OFFER or ACK before passing the request to the
/// allocator. Include the IPv4 and UDP headers, message type, seven
/// four-byte options, end marker and every option 61 fragment header.
fn echo_fits(
  kind : MessageType,
  size : Array[Byte]?,
  id : Array[Byte]?,
) -> Bool {
  let maximum = match size {
    None => 576
    Some([hi, lo]) => (hi.to_int() << 8) | lo.to_int()
    _ => return false
  }
  guard maximum >= 576 else { return false }
  guard id is Some(bytes) else { return true }
  let length = bytes.length()
  guard length >= 2 else { return false }
  // RFC 2131 table 5 omits option 57 in both messages. Neither has a
  // response, even for a client that negotiated a larger ACK earlier.
  if kind is (Release | Decline) {
    return true
  }
  let total = 28 + 240 + 3 + 7 * 6 + 1 + length + 2 * ((length + 254) / 255)
  total <= maximum && total <= 1500
}

///|
/// RFC 2131 tables 4 and 5. A requested address without a server is
/// INIT-REBOOT. Renewal and rebinding carry only the current address.
fn client_message(
  kind : MessageType,
  ciaddr : UInt32,
  requested : UInt32?,
  server : UInt32?,
  lease : UInt32?,
) -> Bool {
  match kind {
    Discover => ciaddr == 0U && server is None
    Request if ciaddr == 0U => requested is Some(_)
    Request => requested is None && server is None
    Decline =>
      ciaddr == 0U && requested is Some(_) && server is Some(_) && lease is None
    Release =>
      ciaddr != 0U && requested is None && server is Some(_) && lease is None
    Inform =>
      ciaddr != 0U && requested is None && server is None && lease is None
  }
}

///|
/// Accept one directly attached Ethernet client's UDP payload. Return
/// owned fields so the driver can immediately reuse its receive buffer.
pub fn parse(data : BytesView) -> Request? {
  guard data.length() >= 240 &&
    data.length() <= 1472 &&
    data[:4].equal_to_bytes(b"\x01\x01\x06\x00") &&
    data[16:28].equal_to_bytes(
      b"\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00",
    ) &&
    data[236:240].equal_to_bytes(b"\x63\x82\x53\x63") &&
    (data[28] & 1) == 0 &&
    !data[28:34].equal_to_bytes(b"\x00\x00\x00\x00\x00\x00") else {
    return None
  }
  let fields = FixedArray::make(62, None)
  guard collect_options(fields, data[240:], overloaded=false) else {
    return None
  }
  let overload = match fields[52] {
    None => 0
    Some([value]) if value >= 1 && value <= 3 => value.to_int()
    _ => return None
  }
  if (overload & 1) != 0 &&
    !collect_options(fields, data[108:236], overloaded=true) {
    return None
  }
  if (overload & 2) != 0 &&
    !collect_options(fields, data[44:108], overloaded=true) {
    return None
  }
  let kind : MessageType = match fields[53] {
    Some([1]) => Discover
    Some([3]) => Request
    Some([4]) => Decline
    Some([7]) => Release
    Some([8]) => Inform
    _ => return None
  }
  let ciaddr = word(data[12], data[13], data[14], data[15])
  let requested = option_word(fields[50])
  let lease_seconds = option_word(fields[51])
  let server_id = option_word(fields[54])
  guard (fields[50] is None || requested is Some(_)) &&
    (fields[51] is None || lease_seconds is Some(_)) &&
    (fields[54] is None || server_id is Some(_)) &&
    echo_fits(kind, fields[57], fields[61]) &&
    client_message(kind, ciaddr, requested, server_id, lease_seconds) else {
    return None
  }
  for code in [12, 55] {
    if fields[code] is Some(bytes) && (bytes.is_empty() || bytes.length() > 255) {
      return None
    }
  }
  Some({
    kind,
    xid: word(data[4], data[5], data[6], data[7]),
    broadcast: (data[10] & 0x80) != 0,
    ciaddr,
    chaddr: data[28:34].to_owned(),
    client_id: fields[61].map(bytes => Bytes::from_array(bytes[:])),
    requested,
    server_id,
    lease_seconds,
    parameters: fields[55].map(bytes => Bytes::from_array(bytes[:])),
    hostname: fields[12].map(bytes => Bytes::from_array(bytes[:])),
  })
}
