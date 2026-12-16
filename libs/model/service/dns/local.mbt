///|
/// Local Internet records. IPv4 uses a network-order number, IPv6 uses
/// sixteen octets and each TXT record holds one character-string.
#derive(Eq, Debug)
pub(all) enum Value {
  A(UInt32)
  Aaaa(Bytes)
  Txt(Bytes)
}

///|
#derive(Eq, Debug)
struct Record {
  owner : Bytes
  qtype : Int32
  ttl : UInt32
  data : Bytes
}

///|
fn address_data(ip : UInt32) -> Bytes {
  Bytes::from_array([
    (ip >> 24).to_byte(),
    (ip >> 16).to_byte(),
    (ip >> 8).to_byte(),
    ip.to_byte(),
  ])
}

///|
/// Validate configuration once at the service boundary. A zero lifetime
/// keeps transient diagnostics and recovery addresses out of client caches.
pub fn Record::new(
  owner : String,
  value : Value,
  ttl~ : UInt32 = 0U,
) -> Record? {
  guard ttl <= 0x7fffffffU && local_name(owner) is Some(name) else {
    return None
  }
  let (qtype, data) = match value {
    A(address) => (1, address_data(address))
    Aaaa(bytes) if bytes.length() == 16 => (28, bytes)
    Txt(text) if text.length() <= 255 =>
      (16, Bytes::from_array([text.length().to_byte()]) + text)
    Aaaa(_) | Txt(_) => return None
  }
  Some({ owner: name, qtype, ttl, data, })
}

///|
fn Record::append(self : Record, out : Array[Byte], ttl : UInt32) -> Unit {
  put16(out, 0xc00c) // owner is the original question at byte 12
  put16(out, self.qtype)
  put16(out, 1)
  put16(out, (ttl >> 16).reinterpret_as_int())
  put16(out, (ttl & 0xffffU).reinterpret_as_int())
  put16(out, self.data.length())
  for byte in self.data {
    out.push(byte)
  }
}

///|
/// Answer configured names even without an upstream. A known owner with
/// no matching type yields NODATA. A missing test name yields NXDOMAIN.
/// None leaves an external name to the caller's forwarding policy.
pub fn Query::answer_local(
  self : Query,
  records : ArrayView[Record],
  tcp~ : Bool,
  recursive~ : Bool = false,
  leased? : LanNames,
) -> Bytes? {
  guard self.qclass == 1 else { return Some(self.error(5, recursive~)) }
  guard records.length() <= 64 else { return Some(self.error(2, recursive~)) }
  let flags = if recursive { 0x0480 } else { 0x0400 }
  let mut found = false
  let mut count = 0
  let mut size = self.question_end + (if self.edns { 11 } else { 0 })
  // RFC 2181 §5.2. One owner and class, with three possible RRsets.
  // Collect each minimum during sizing so ANY needs no temporary table.
  let mut a_ttl = 0x7fffffffU
  let mut aaaa_ttl = 0x7fffffffU
  let mut txt_ttl = 0x7fffffffU
  for record in records {
    if self.name == record.owner {
      found = true
      if self.qtype == record.qtype || self.qtype == 255 {
        count += 1
        size += 12 + record.data.length()
        match record.qtype {
          1 => a_ttl = a_ttl.min(record.ttl)
          28 => aaaa_ttl = aaaa_ttl.min(record.ttl)
          _ => txt_ttl = txt_ttl.min(record.ttl)
        }
      }
    }
  }
  // A configured owner takes precedence for every type, including
  // queries for a type absent from its configured RRsets.
  if !found && leased is Some(names) && self.is_lan() {
    if names.entries.get(self.name) is Some(Some(address)) {
      return self.answer_local([address], tcp~, recursive~)
    }
    found = self.name == LAN_ZONE && names.visible > 0
  }
  // Match a complete label to keep test names local (RFC 6761 §6.2).
  if !found {
    guard in_zone(self.name, b"\x04test\x00") else { return None }
    // RFC 8020 §3.1. Empty non-terminals exist even without records of
    // their own. Restrict this inference to the locally served test zone.
    found = records.any(record => in_zone(record.owner, self.name))
  }
  if !tcp && size > self.udp_size {
    return Some(self.truncated(flags))
  }
  let rcode = if found { 0 } else { 3 }
  let out = self.answer(flags, rcode, count)
  for record in records {
    if self.name == record.owner &&
      (self.qtype == record.qtype || self.qtype == 255) {
      let ttl = match record.qtype {
        1 => a_ttl
        28 => aaaa_ttl
        _ => txt_ttl
      }
      record.append(out, ttl)
    }
  }
  Some(self.finish(out, rcode))
}
