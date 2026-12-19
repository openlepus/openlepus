///|
/// A client-side DNS lookup. The adapter owns transaction IDs, peer matching,
/// timeouts and TCP retry. This value contains no transport or clock state.
pub struct Lookup {
  query : Query
}

///|
#derive(Eq, Debug)
pub(all) enum LookupReply {
  Truncated
  Complete(rcode~ : Int32, answers~ : Array[LookupRecord])
}

///|
/// Owner and alias names are canonical uncompressed DNS wire names.
#derive(Eq, Debug)
pub(all) struct LookupRecord {
  owner : Bytes
  value : LookupValue
}

///|
#derive(Eq, Debug)
pub(all) enum LookupValue {
  Address4(Bytes)
  Address6(Bytes)
  Alias(Bytes)
}

///|
/// Create a standard recursive A or AAAA lookup with a caller-supplied ID.
/// Names are ASCII DNS names and may include a trailing root dot.
pub fn Lookup::new(name : String, id : UInt16, ipv6~ : Bool = false) -> Lookup? {
  guard local_name(name) is Some(wire) else { return None }
  let xid = id.to_uint()
  let packet = Bytes::from_array([(xid >> 8).to_byte(), xid.to_byte()]) +
    b"\x01\x00\x00\x01\x00\x00\x00\x00\x00\x00" +
    wire +
    (if ipv6 { b"\x00\x1c\x00\x01" } else { b"\x00\x01\x00\x01" })
  guard parse(packet[:]) is Ask(query) else { return None }
  Some({ query, })
}

///|
pub fn Lookup::packet(self : Lookup) -> Bytes {
  self.query.packet
}

///|
/// Reject unrelated or malformed responses. Source endpoint and datagram
/// truncation must be checked by the adapter before this function is called.
pub fn Lookup::receive(self : Lookup, data : BytesView) -> LookupReply? {
  match check_response(self.query, self.query.id, data) {
    None => None
    Some(Truncated) => Some(Truncated)
    Some(Complete(valid)) => {
      let answers : Array[LookupRecord] = []
      let mut offset = self.query.question_end
      for _ in 0..<get16(data, 6) {
        guard read_name(data, offset) is Some((owner, header)) else {
          return None
        }
        let kind = get16(data, header)
        let class = get16(data, header + 2)
        let start = header + 10
        let end = start + get16(data, header + 8)
        if class == 1 {
          let value = match kind {
            1 => Some(Address4(data[start:end].to_owned()))
            28 => Some(Address6(data[start:end].to_owned()))
            5 => read_name(data, start).map(pair => Alias(pair.0))
            _ => None
          }
          if value is Some(value) {
            answers.push({ owner, value, })
          }
        }
        offset = end
      }
      Some(Complete(rcode=valid.rcode, answers~))
    }
  }
}
