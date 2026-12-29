///|
/// A single unique IPv4 owner on one link. A new address or interface needs
/// a new responder. Times are monotonic milliseconds supplied by the caller.
priv enum Claim {
  Probing(Int32)
  Owned
  Conflict
}

///|
struct Mdns {
  owner : Bytes
  address : Bytes
  mut claim : Claim
  mut due : UInt64?
  mut last : UInt64
}

///|
#derive(Eq, Debug)
pub(all) enum MdnsReply {
  Multicast(Bytes)
  Unicast(Bytes)
}

///|
/// ```mbt check
/// test {
///   let link = @dns.Mdns::new("router.local", 0x0a2a0001U, 0UL, 50U).unwrap()
///   assert_eq(link.tick(49UL), None)
/// }
/// ```
pub fn Mdns::new(
  name : String,
  ip : UInt32,
  now_ms : UInt64,
  jitter : UInt32,
) -> Mdns? {
  guard local_name(name) is Some(owner) &&
    owner.length() >= 9 &&
    owner[0].to_int() + 8 == owner.length() &&
    owner[owner.length() - 7:] == b"\x05local\x00"[:] &&
    ip != 0U &&
    ip < 0xe0000000U else {
    return None
  }
  Some({
    owner,
    address: address_data(ip),
    claim: Probing(0),
    due: Some(now_ms + (jitter % 251U).to_uint64()),
    last: now_ms,
  })
}

///|
fn Mdns::record(self : Mdns, ttl : Int32, flush : Bool) -> Bytes {
  self.owner +
  b"\x00\x01" +
  Bytes::from_array([
    if flush {
      128
    } else {
      0
    },
    1,
    0,
    0,
    0,
    ttl.to_byte(),
    0,
    4,
  ]) +
  self.address
}

///|
fn Mdns::announce(self : Mdns, now : UInt64, ttl : Int32) -> MdnsReply {
  self.last = now
  Multicast(
    b"\x00\x00\x84\x00\x00\x00\x00\x01\x00\x00\x00\x00" + self.record(ttl, true),
  )
}

///|
/// Send three probes 250 ms apart, then two announcements one second apart.
/// Late polls schedule from actual transmission to avoid bursts.
pub fn Mdns::tick(self : Mdns, now_ms : UInt64) -> MdnsReply? {
  guard self.due is Some(t) && now_ms >= t else { return None }
  match self.claim {
    Probing(n) if n < 3 => {
      self.due = Some(now_ms + 250UL)
      self.claim = Probing(n + 1)
      Some(
        Multicast(
          b"\x00\x00\x00\x00\x00\x01\x00\x00\x00\x01\x00\x00" +
          self.owner +
          b"\x00\xff\x80\x01" +
          self.record(120, false),
        ),
      )
    }
    Probing(_) => {
      self.claim = Owned
      self.due = Some(now_ms + 1000UL)
      Some(self.announce(now_ms, 120))
    }
    Owned => {
      self.due = None
      Some(self.announce(now_ms, 120))
    }
    Conflict => None
  }
}

///|
pub fn Mdns::next_due(self : Mdns) -> UInt64? {
  self.due
}

///|
pub fn Mdns::owned(self : Mdns) -> Bool {
  self.claim is Owned
}

///|
pub fn Mdns::conflict(self : Mdns) -> Bool {
  self.claim is Conflict
}

///|
/// Withdraw only an owned name. The adapter retires this instance.
pub fn Mdns::withdraw(self : Mdns) -> MdnsReply? {
  guard self.claim is Owned else { return None }
  self.claim = Probing(0)
  self.due = None
  Some(self.announce(self.last, 0))
}

///|
/// RFC 6762 IPv4 A subset. The adapter admits local sources and supplies
/// their UDP port. Validate the entire message before changing ownership.
pub fn Mdns::receive(
  self : Mdns,
  packet : BytesView,
  port : Int32,
  now_ms : UInt64,
) -> MdnsReply? {
  guard !(self.claim is Conflict) &&
    packet.length() is (12..<=1472) &&
    port is (1..<=65535) else {
    return None
  }
  let flags = get16(packet, 2)
  let response = (flags & 0x8000) != 0
  let legacy = port != 5353
  guard (flags & 0x780f) == 0 && !(response && legacy) else { return None }
  let questions = get16(packet, 4)
  let answers = get16(packet, 6)
  let authority = get16(packet, 8)
  let total = answers + authority + get16(packet, 10)
  guard questions <= 16 && total <= 32 && (!legacy || questions == 1) else {
    return None
  }
  let mut pos = 12
  let mut interested = false
  let mut qu = true
  for _ in 0..<questions {
    guard read_name(packet, pos) is Some((name, next)) &&
      next + 4 <= packet.length() else {
      return None
    }
    let kind = get16(packet, next)
    let class = get16(packet, next + 2)
    if name == self.owner && (kind == 1 || kind == 255) && (class & 0x7fff) == 1 {
      interested = true
      if class == 1 {
        qu = false
      }
    }
    pos = next + 4
  }
  let question_end = pos
  let mut known = false
  let mut conflict = false
  let mut rival = false
  for i in 0..<total {
    guard read_name(packet, pos) is Some((name, next)) &&
      next + 10 <= packet.length() else {
      return None
    }
    let len = get16(packet, next + 8)
    pos = next + 10 + len
    guard pos <= packet.length() else { return None }
    if name == self.owner &&
      get16(packet, next) == 1 &&
      (get16(packet, next + 2) & 0x7fff) == 1 {
      guard len == 4 else { return None }
      let ttl = lifetime(packet, next + 4)
      let address = packet[next + 10:pos]
      if address == self.address[:] {
        if i < answers && ttl >= 60 {
          known = true
        }
      } else if response && ttl > 0 {
        conflict = true
      } else if !response &&
        !legacy &&
        interested &&
        i >= answers &&
        i < answers + authority {
        rival = true
        if address.to_owned() > self.address && self.claim is Probing(_) {
          conflict = true
        }
      }
    }
  }
  guard pos == packet.length() else { return None }
  if conflict {
    // Fixed certificate names cannot be silently suffixed. Stop claiming
    // this name until the adapter starts a fresh link session.
    self.claim = Conflict
    self.due = None
    return None
  }
  guard self.claim is Owned && !response && interested && !known else {
    return None
  }
  if legacy {
    return Some(
      Unicast(
        packet[:2].to_owned() +
        b"\x84\x00\x00\x01\x00\x01\x00\x00\x00\x00" +
        packet[12:question_end].to_owned() +
        self.record(10, false),
      ),
    )
  }
  guard now_ms >= self.last else { return None }
  let elapsed = now_ms - self.last
  if qu && elapsed < 30000UL {
    return Some(
      Unicast(
        b"\x00\x00\x84\x00\x00\x00\x00\x01\x00\x00\x00\x00" +
        self.record(120, true),
      ),
    )
  }
  if !@rules.multicast_due(elapsed, rival) {
    return None
  }
  if self.due is Some(_) {
    self.due = None
  }
  Some(self.announce(now_ms, 120))
}
