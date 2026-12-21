///|
/// Cache only complete, small messages. Larger DNS messages still pass
/// through the same structural and transaction checks.
const CACHE_BYTES = 4096

///|
priv struct Lifetime {
  offset : Int32
  seconds : Int32
}

///|
/// RFC 2181 §5.2 treats the sole configured upstream as authoritative.
/// Hold only TTL offsets per set until its shortest lifetime is known.
/// The grouping is temporary and bounded by the records in one message.
priv struct RRset {
  mut seconds : Int32
  offsets : Array[Int32]
}

///|
priv struct Validated {
  packet : Bytes
  rcode : Int32
  has_opt : Bool
  cache_end : Int32
  lifetimes : Array[Lifetime]
}

///|
priv enum Checked {
  Truncated
  Complete(Validated)
}

///|
/// RFC 2181 §8. A high bit means zero, even on the first delivery.
fn lifetime(data : BytesView, offset : Int32) -> Int32 {
  let hi = get16(data, offset)
  if hi >= 0x8000 {
    0
  } else {
    (hi << 16) | get16(data, offset + 2)
  }
}

///|
fn write_lifetime(
  out : FixedArray[Byte],
  offset : Int32,
  value : Int32,
) -> Unit {
  out[offset] = (value >> 24).to_byte()
  out[offset + 1] = (value >> 16).to_byte()
  out[offset + 2] = (value >> 8).to_byte()
  out[offset + 3] = value.to_byte()
}

///|
/// Compare whole labels of canonical wire names, including the root.
fn in_zone(name : Bytes, zone : Bytes) -> Bool {
  let start = name.length() - zone.length()
  let mut offset = 0
  while offset < start {
    offset += 1 + name[offset].to_int()
  }
  offset == start && name[offset:] == zone[:]
}

///|
/// Stay inside RDLENGTH while allowing pointers to earlier fields.
/// Unknown types are opaque (RFC 5625 §4.1).
fn valid_rdata(data : BytesView, start : Int32, kind : Int32) -> Bool {
  let length = data.length() - start
  match kind {
    1 => length == 4
    28 => length == 16
    2 | 5 | 12 | 15 | 33 | 39 => {
      let prefix = match kind {
        15 => 2
        33 => 6
        _ => 0
      }
      read_name(data, start + prefix) is Some((_, end)) && end == data.length()
    }
    6 =>
      read_name(data, start) is Some((_, after_master)) &&
      read_name(data, after_master) is Some((_, after_mailbox)) &&
      after_mailbox + 20 == data.length()
    16 => {
      let mut i = start
      while i < data.length() {
        i += 1 + data[i].to_int()
      }
      length > 0 && i == data.length()
    }
    _ => true
  }
}

///|
/// Peer and local endpoint matching are properties of the adapter's
/// connected socket. Match the rest of RFC 5452 §9.1 here, including for
/// a truncated response before granting a TCP retry.
fn check_response(query : Query, xid : Int32, data : BytesView) -> Checked? {
  guard data.length() is (12..<=MAX_PACKET) &&
    @rules.reply_header(
      xid,
      get16(data, 0),
      get16(data, 2) & 0xf800,
      get16(data, 4),
    ) &&
    read_name(data, 12) is Some((name, end)) &&
    end + 4 <= data.length() &&
    @rules.same_question(
      name == query.name,
      end + 4,
      query.question_end,
      get16(data, end),
      query.qtype,
      get16(data, end + 2),
      query.qclass,
    ) else {
    return None
  }
  let flags = get16(data, 2)
  if (flags & 0x0200) != 0 {
    return Some(Truncated)
  }
  let answers = get16(data, 6)
  let authority_end = answers + get16(data, 8)
  let records = authority_end + get16(data, 10)
  let mut offset = query.question_end
  // A record needs at least the root label and ten bytes of metadata.
  guard records <= (data.length() - offset) / 11 else { return None }
  let out = data.to_fixedarray()
  let sets : Map[(Bytes, Int32, Int32), RRset] = Map([])
  let mut rcode = flags & 15
  let mut has_opt = false
  let mut cache_end = data.length()
  let mut cacheable = data.length() <= CACHE_BYTES
  let mut direct = false
  let mut soa = false
  for index in 0..<records {
    let start = offset
    guard read_name(data, start) is Some((owner, header)) &&
      header + 10 <= data.length() else {
      return None
    }
    let kind = get16(data, header)
    let cls = get16(data, header + 2)
    let ttl = header + 4
    let rdata = header + 10
    offset = rdata + get16(data, header + 8)
    guard offset <= data.length() else { return None }
    if kind == 41 {
      // OPT is transaction-specific. Only a final empty OPT can be
      // removed without moving any following compression targets.
      guard query.edns &&
        index >= authority_end &&
        !has_opt &&
        header == start + 1 &&
        data[start] == 0 &&
        valid_options(data[rdata:offset]) else {
        return None
      }
      has_opt = true
      // OPT CLASS describes this responder, not the upstream's path.
      out[header + 2] = (MAX_UDP >> 8).to_byte()
      out[header + 3] = MAX_UDP.to_byte()
      rcode = rcode | (data[ttl].to_int() << 4)
      if offset != data.length() ||
        rdata != offset ||
        data[ttl + 1] != 0 ||
        (get16(data, ttl + 2) & 0x7fff) != 0 {
        cacheable = false
      }
      cache_end = start
      continue
    }
    guard valid_rdata(data[:offset], rdata, kind) else { return None }
    if cls != query.qclass || kind is (24 | 250) {
      cacheable = false
    }
    if index < answers && owner == query.name && kind == query.qtype {
      direct = true
    }
    let mut seconds = lifetime(data, ttl)
    if kind == 6 &&
      index >= answers &&
      index < authority_end &&
      answers == 0 &&
      rcode is (0 | 3) {
      // RFC 2308 §5. The negative lifetime is carried in the SOA TTL.
      // Leave the SOA's MINIMUM field unchanged when aging the packet.
      if soa || !in_zone(query.name, owner) {
        cacheable = false
      }
      soa = true
      seconds = seconds.min(lifetime(data, offset - 4))
    }
    let set = sets.get_or_init((owner, cls, kind), () => {
      seconds,
      offsets: [],
    })
    set.seconds = set.seconds.min(seconds)
    set.offsets.push(ttl)
    if seconds == 0 {
      cacheable = false
    }
  }
  guard offset == data.length() else { return None }
  // Do not infer a name-wide negative entry from an alias, or cache
  // a referral as NODATA. Relay these packets only to the live caller.
  if !cacheable || !((direct && rcode == 0) || (soa && rcode is (0 | 3))) {
    cache_end = 0
  }
  let lifetimes : Array[Lifetime] = []
  for _, set in sets {
    for offset in set.offsets {
      write_lifetime(out, offset, set.seconds)
      if cache_end > 0 {
        lifetimes.push({ offset, seconds: set.seconds, })
      }
    }
  }
  Some(
    Complete({
      packet: Bytes::from_array(out[:]),
      rcode,
      has_opt,
      cache_end,
      lifetimes,
    }),
  )
}
