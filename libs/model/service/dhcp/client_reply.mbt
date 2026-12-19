///|
/// A bounded, syntactically valid server reply. The client state machine must
/// still match its transaction, hardware/client identity and server, then
/// validate the complete lease against current device settings.
#derive(Eq, Debug)
pub(all) struct ClientReply {
  kind : ReplyType
  xid : UInt32
  chaddr : Bytes
  client_id : Bytes?
  server_id : UInt32
  address : UInt32
  mask : UInt32?
  routers : Array[UInt32]?
  resolvers : Array[UInt32]?
  ntp : Array[UInt32]?
  lease_seconds : UInt32?
  renewal_seconds : UInt32?
  rebinding_seconds : UInt32?
}

///|
fn option_words(bytes : Array[Byte]?, maximum : Int32) -> Array[UInt32]? {
  guard bytes is Some(values) &&
    !values.is_empty() &&
    values.length() % 4 == 0 &&
    values.length() / 4 <= maximum else {
    return None
  }
  let result : Array[UInt32] = []
  for offset = 0; offset < values.length(); offset = offset + 4 {
    result.push(
      word(
        values[offset],
        values[offset + 1],
        values[offset + 2],
        values[offset + 3],
      ),
    )
  }
  Some(result)
}

///|
/// Parse at most one IPv4-MTU-sized DHCP server UDP payload. RFC 3396
/// fragments are concatenated in options, file, sname order before fixed-size
/// fields are validated. No network or clock operation occurs here.
pub fn parse_client_reply(data : BytesView) -> ClientReply? {
  guard data.length() >= 240 &&
    data.length() <= 1472 &&
    data[0] == 2 &&
    data[1] == 1 &&
    data[2] == 6 &&
    data[236:240].equal_to_bytes(b"\x63\x82\x53\x63") &&
    (data[28] & 1) == 0 &&
    !data[28:34].equal_to_bytes(b"\x00\x00\x00\x00\x00\x00") else {
    return None
  }
  let fields = FixedArray::make(62, None)
  guard collect_options(fields, data[240:], overloaded=false, reply=true) else {
    return None
  }
  let overload = match fields[52] {
    None => 0
    Some([value]) if value >= 1 && value <= 3 => value.to_int()
    _ => return None
  }
  if (overload & 1) != 0 &&
    !collect_options(fields, data[108:236], overloaded=true, reply=true) {
    return None
  }
  if (overload & 2) != 0 &&
    !collect_options(fields, data[44:108], overloaded=true, reply=true) {
    return None
  }
  let kind : ReplyType = match fields[53] {
    Some([2]) => Offer
    Some([5]) => Ack
    Some([6]) => Nak
    _ => return None
  }
  guard option_word(fields[54]) is Some(server_id) && server_id != 0U else {
    return None
  }
  let mask = option_word(fields[1])
  let lease_seconds = option_word(fields[51])
  let renewal_seconds = option_word(fields[58])
  let rebinding_seconds = option_word(fields[59])
  let routers = option_words(fields[3], 32)
  let resolvers = option_words(fields[6], 32)
  let ntp = option_words(fields[42], 32)
  guard (fields[1] is None || mask is Some(_)) &&
    (fields[51] is None || lease_seconds is Some(_)) &&
    (fields[58] is None || renewal_seconds is Some(_)) &&
    (fields[59] is None || rebinding_seconds is Some(_)) &&
    (fields[3] is None || routers is Some(_)) &&
    (fields[6] is None || resolvers is Some(_)) &&
    (fields[42] is None || ntp is Some(_)) else {
    return None
  }
  let client_id = match fields[61] {
    None => None
    Some(bytes) if bytes.length() >= 2 && bytes.length() <= 255 =>
      Some(Bytes::from_array(bytes[:]))
    _ => return None
  }
  Some({
    kind,
    xid: word(data[4], data[5], data[6], data[7]),
    chaddr: data[28:34].to_owned(),
    client_id,
    server_id,
    address: word(data[16], data[17], data[18], data[19]),
    mask,
    routers,
    resolvers,
    ntp,
    lease_seconds,
    renewal_seconds,
    rebinding_seconds,
  })
}
