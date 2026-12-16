///|
/// Policy limit for datagrams. TCP framing uses the full 16-bit length.
pub const MAX_UDP : Int32 = 1232

///|
pub const MAX_PACKET : Int32 = 65535

///|
/// A single standard question. The canonical name uses uncompressed,
/// length-prefixed labels with ASCII case folded. The owned packet retains
/// the client's spelling and any EDNS options for forwarding.
#derive(Eq, Debug)
pub struct Query {
  packet : Bytes
  id : Int32
  flags : Int32
  name : Bytes
  qtype : Int32
  qclass : Int32
  question_end : Int32
  edns : Bool
  udp_size : Int32
  dnssec_ok : Bool
}

///|
/// Ignore non-queries. Send Respond directly, without upstream work.
#derive(Eq, Debug)
pub(all) enum Parsed {
  Ignore
  Respond(Bytes)
  Ask(Query)
}

///|
/// Unknown EDNS options are opaque. Check option boundaries independently
/// of the enclosing resource record's data length.
fn valid_options(data : BytesView) -> Bool {
  let mut i = 0
  while i < data.length() {
    guard i + 4 <= data.length() else { return false }
    i += 4 + get16(data, i + 2)
  }
  i == data.length()
}

///|
fn header_error(data : BytesView, rcode : Int32) -> Parsed {
  // Echo opcode, recursion desired and checking disabled.
  let flags = 0x8000 | (get16(data, 2) & 0x7910) | rcode
  Respond(
    Bytes::from_array([
      data[0],
      data[1],
      (flags >> 8).to_byte(),
      flags.to_byte(),
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
    ]),
  )
}

///|
/// Decode one DNS message, excluding the TCP length prefix. This endpoint
/// handles standard single-question lookups and an optional OPT record.
pub fn parse(data : BytesView) -> Parsed {
  guard data.length() >= 12 &&
    data.length() <= MAX_PACKET &&
    (data[2] & 0x80) == 0 else {
    return Ignore
  }
  let flags = get16(data, 2)
  if (flags & 0x7800) != 0 {
    return header_error(data, 4)
  }
  // RFC 9619 §4. Zero-question extensions are outside this profile.
  let count = get16(data, 4)
  if count == 0 {
    return header_error(data, 4)
  }
  guard count == 1 &&
    get16(data, 6) == 0 &&
    get16(data, 8) == 0 &&
    read_name(data, 12) is Some((name, end)) &&
    end + 4 <= data.length() else {
    return header_error(data, 1)
  }
  let question_end = end + 4
  let extra = data[question_end:]
  let additional = get16(data, 10)
  let edns = additional > 0 &&
    extra.length() >= 3 &&
    extra[0] == 0 &&
    get16(extra, 1) == 41
  let sized = edns && extra.length() >= 11
  let query : Query = {
    packet: data.to_owned(),
    id: get16(data, 0),
    flags,
    name,
    qtype: get16(data, end),
    qclass: get16(data, end + 2),
    question_end,
    edns,
    udp_size: if sized {
      get16(extra, 3).clamp(min=512, max=MAX_UDP)
    } else {
      512
    },
    dnssec_ok: sized && (extra[7] & 0x80) != 0,
  }
  if additional == 0 {
    guard extra.is_empty() else {
      return Respond(query.error(1, recursive=false))
    }
  } else {
    // RFC 6891 §§6–7. Answer EDNS errors with one fresh OPT, including
    // the high RCODE bits and the supported version for BADVERS.
    guard additional == 1 && sized && extra.length() == 11 + get16(extra, 9) else {
      return Respond(query.error(1, recursive=false))
    }
    if extra[6] != 0 {
      return Respond(query.error(16, recursive=false))
    }
    guard valid_options(extra[11:]) else {
      return Respond(query.error(1, recursive=false))
    }
  }
  Ask(query)
}
