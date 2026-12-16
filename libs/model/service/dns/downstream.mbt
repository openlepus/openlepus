///|
/// Compose replies with the original question and a new OPT per exchange.
/// Neither transaction IDs nor path-specific OPT records belong in a cache.
fn Query::answer(
  self : Query,
  flags : Int32,
  rcode : Int32,
  count : Int32,
) -> Array[Byte] {
  let out : Array[Byte] = []
  put16(out, self.id)
  put16(out, 0x8000 | (self.flags & 0x0110) | flags | (rcode & 15))
  put16(out, 1)
  put16(out, count)
  put16(out, 0)
  put16(out, if self.edns { 1 } else { 0 })
  for byte in self.packet[12:self.question_end] {
    out.push(byte)
  }
  out
}

///|
fn Query::finish(self : Query, out : Array[Byte], rcode : Int32) -> Bytes {
  if self.edns {
    out.push(0)
    put16(out, 41)
    put16(out, MAX_UDP)
    out.push((rcode >> 4).to_byte())
    out.push(0)
    put16(out, if self.dnssec_ok { 0x8000 } else { 0 })
    put16(out, 0)
  }
  Bytes::from_array(out[:])
}

///|
pub fn Query::error(
  self : Query,
  rcode : Int32,
  recursive~ : Bool = true,
) -> Bytes {
  let flags = if recursive { 0x0080 } else { 0 }
  self.finish(self.answer(flags, rcode, 0), rcode)
}

///|
/// RFC 2181 §9. Drop whole record sets and reserve room for the question
/// and OPT. The client can repeat the question over TCP.
fn Query::truncated(self : Query, flags : Int32) -> Bytes {
  let rcode = flags & 15
  self.finish(self.answer((flags & 0x0480) | 0x0200, rcode, 0), rcode)
}

///|
/// Deliver a validated response or cache hit. The caller checks the
/// question, except that NXDOMAIN may satisfy a different question type.
/// A live OPT is only valid on the matching EDNS transaction.
pub fn Query::downstream(
  self : Query,
  response : Bytes,
  tcp~ : Bool,
  has_opt~ : Bool = false,
) -> Bytes {
  guard response.length() >= self.question_end && (!has_opt || self.edns) else {
    return self.error(2)
  }
  let append_opt = self.edns && !has_opt
  let size = response.length() + (if append_opt { 11 } else { 0 })
  if size > MAX_PACKET || (!tcp && size > self.udp_size) {
    return self.truncated(get16(response[:], 2))
  }
  let out = response.to_array()
  out[0] = self.packet[0]
  out[1] = self.packet[1]
  out[2] = (out[2] & 0xfe) | (self.packet[2] & 1)
  out[3] = (out[3] & 0xef) | (self.packet[3] & 0x10)
  for i in 12..<self.question_end {
    out[i] = self.packet[i]
  }
  if append_opt {
    let count = get16(response[:], 10) + 1
    out[10] = (count >> 8).to_byte()
    out[11] = count.to_byte()
    self.finish(out, 0)
  } else {
    Bytes::from_array(out[:])
  }
}
