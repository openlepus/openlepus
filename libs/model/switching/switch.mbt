///|
/// Access rejects tagged ingress. Trunk accepts the listed tagged VIDs.
/// A native VID of zero selects a tagged-only trunk.
pub(all) enum Mode {
  Access(Int32)
  Trunk(Int32, FixedArray[Int32])
}

///|
/// The PVID is also the one untagged egress VLAN, if present.
priv struct Port {
  pvid : Int32
  trunk : Bool
  enabled : Bool
  isolated : Bool
}

///|
/// Five ports share a bounded table keyed by VLAN and source MAC.
/// Each VLAN has a five-bit membership mask.
struct Switch {
  mac : FixedArray[Int64]
  vid : FixedArray[Int32]
  port : FixedArray[Int32]
  seen : FixedArray[Int64]
  ports : FixedArray[Port]
  members : FixedArray[Byte]
  rx : FixedArray[Int64]
  tx : FixedArray[Int64]
  received : FixedArray[Int64]
  sent : FixedArray[Int64]
  drops : FixedArray[Int64]
  expiry : Int64
}

///|
/// Start with all ports in access VLAN 1. Time is monotonic milliseconds.
pub fn Switch::new(expiry_ms~ : Int64) -> Switch {
  let members = FixedArray::make(4095, b'\x00')
  members[1] = b'\x1f'
  {
    mac: FixedArray::make(64, 0L),
    vid: FixedArray::make(64, 0),
    port: FixedArray::make(64, 0),
    seen: FixedArray::make(64, 0L),
    ports: FixedArray::make(5, {
      pvid: 1,
      trunk: false,
      enabled: true,
      isolated: false,
    }),
    members,
    rx: FixedArray::make(5, 0L),
    tx: FixedArray::make(5, 0L),
    received: FixedArray::make(5, 0L),
    sent: FixedArray::make(5, 0L),
    drops: FixedArray::make(5, 0L),
    expiry: expiry_ms,
  }
}

///|
/// Validate before changing membership. Flush learned addresses on the
/// reconfigured port. Two isolated ports cannot exchange frames directly.
pub fn Switch::configure(
  self : Switch,
  port : Int32,
  mode : Mode,
  enabled~ : Bool,
  isolated~ : Bool,
) -> Bool {
  guard port >= 1 && port <= 5 else { return false }
  let (pvid, trunk, tagged) = match mode {
    Access(v) => (v, false, FixedArray::make(0, 0))
    Trunk(v, ids) => (v, true, ids)
  }
  guard pvid >= 0 &&
    pvid < 4095 &&
    (pvid != 0 || tagged.length() > 0) &&
    tagged.length() <= 4094 else {
    return false
  }
  for id in tagged {
    if id < 1 || id >= 4095 || id == pvid {
      return false
    }
  }
  let bit = 1 << (port - 1)
  for i in 1..<4095 {
    self.members[i] = (self.members[i].to_int() & (31 ^ bit)).to_byte()
  }
  if pvid != 0 {
    self.members[pvid] = (self.members[pvid].to_int() | bit).to_byte()
  }
  for id in tagged {
    self.members[id] = (self.members[id].to_int() | bit).to_byte()
  }
  self.ports[port - 1] = { pvid, trunk, enabled, isolated, }
  self.flush(port)
  true
}

///|
/// Toggle admission without changing membership, isolation or counters.
pub fn Switch::set_enabled(self : Switch, port : Int32, enabled : Bool) -> Bool {
  guard port >= 1 && port <= 5 else { return false }
  let old = self.ports[port - 1]
  if old.enabled != enabled {
    self.ports[port - 1] = { ..old, enabled, }
    self.flush(port)
  }
  true
}

///|
fn Switch::flush(self : Switch, port : Int32) -> Unit {
  for i in 0..<self.port.length() {
    if self.port[i] == port {
      self.port[i] = 0
    }
  }
}

///|
/// Admitted ingress frames and requested egress copies, before I/O.
pub fn Switch::counts(self : Switch, port : Int32) -> (Int64, Int64) {
  guard port >= 1 && port <= 5 else { return (0L, 0L) }
  (self.rx[port - 1], self.tx[port - 1])
}

///|
/// Admitted bytes, requested output bytes (after tagging and padding),
/// and ingress frames rejected or left without a permitted destination.
pub fn Switch::traffic(self : Switch, port : Int32) -> (Int64, Int64, Int64) {
  guard port >= 1 && port <= 5 else { return (0L, 0L, 0L) }
  (self.received[port - 1], self.sent[port - 1], self.drops[port - 1])
}

///|
/// Update one VLAN's learned addresses and select a candidate port mask.
fn Switch::learn(
  self : Switch,
  vlan : Int32,
  ingress : Int32,
  src : Int64,
  dst : Int64,
  now : Int64,
) -> Int32 {
  let mut free = -1
  let mut oldest = 0
  let mut source = -1
  let mut target = 0
  for i in 0..<self.port.length() {
    if self.port[i] != 0 && now - self.seen[i] >= self.expiry {
      self.port[i] = 0
    }
    if self.port[i] == 0 {
      if free < 0 {
        free = i
      }
      continue
    }
    if self.seen[i] < self.seen[oldest] {
      oldest = i
    }
    if self.vid[i] != vlan {
      continue
    }
    if self.mac[i] == src {
      source = i
    }
    if self.mac[i] == dst {
      target = self.port[i]
    }
  }
  // Resolve the destination before replacing the oldest entry on overflow.
  let slot = if source >= 0 {
    source
  } else if free >= 0 {
    free
  } else {
    oldest
  }
  self.vid[slot] = vlan
  self.mac[slot] = src
  self.port[slot] = ingress
  self.seen[slot] = now
  if src == dst || target == ingress {
    return 0
  }
  if target == 0 {
    31 ^ (1 << (ingress - 1))
  } else {
    1 << (target - 1)
  }
}

///|
/// Output masks use bit zero for port one. The plan is valid for the
/// original input frame only.
pub struct Plan {
  mask : Int32
  tagged : Int32
  priv tci : Int32
  priv skip : Int32
  priv length : Int32
}

///|
let blocked : Plan = { mask: 0, tagged: 0, tci: 0, skip: 0, length: 0, }

///|
fn Switch::reject(self : Switch, index : Int32) -> Plan {
  self.drops[index] += 1L
  blocked
}

///|
fn padded(n : Int32) -> Int32 {
  if n < 60 {
    60
  } else {
    n
  }
}

///|
fn Switch::decide(
  self : Switch,
  ingress : Int32,
  src : Int64,
  dst : Int64,
  now : Int64,
  tci : Int32,
  length : Int32,
) -> Plan {
  let index = ingress - 1
  let input = self.ports[index]
  guard input.enabled &&
    src > 0L &&
    src <= 0xffffffffffffL &&
    (src & 0x010000000000L) == 0L &&
    dst >= 0L &&
    dst <= 0xffffffffffffL &&
    now >= 0L else {
    return self.reject(index)
  }
  let skip = if tci < 0 { 0 } else { 4 }
  let vlan = if tci < 0 { input.pvid } else { tci & 4095 }
  guard vlan >= 1 &&
    vlan <= 4094 &&
    (tci < 0 || input.trunk) &&
    (self.members[vlan].to_int() & (1 << index)) != 0 else {
    return self.reject(index)
  }
  self.rx[index] += 1L
  self.received[index] += length.to_int64()
  let candidates = self.learn(vlan, ingress, src, dst, now) &
    self.members[vlan].to_int()
  let mut mask = 0
  let mut tagged = 0
  for i in 0..<5 {
    let out = self.ports[i]
    let bit = 1 << i
    if (candidates & bit) == 0 ||
      !out.enabled ||
      (input.isolated && out.isolated) {
      continue
    }
    mask = mask | bit
    let add = if out.pvid == vlan { 0 } else { 4 }
    if add != 0 {
      tagged = tagged | bit
    }
    self.tx[i] += 1L
    self.sent[i] += padded(length - skip + add).to_int64()
  }
  if mask == 0 {
    return self.reject(index)
  }
  { mask, tagged, tci: if tci < 0 { vlan } else { tci }, skip, length, }
}

///|
/// Convenience for an untagged minimum-size frame with big-endian MACs.
pub fn Switch::forward(
  self : Switch,
  ingress : Int32,
  src : Int64,
  dst : Int64,
  now : Int64,
) -> Int32 {
  guard ingress >= 1 && ingress <= 5 else { return 0 }
  self.decide(ingress, src, dst, now, -1, 60).mask
}

///|
fn word(frame : FixedArray[Byte], offset : Int32) -> Int32 {
  (frame[offset].to_int() << 8) | frame[offset + 1].to_int()
}

///|
/// Parse one Ethernet frame without FCS. Reject provider and stacked tags,
/// priority-only tags and reserved VIDs before learning.
pub fn Switch::receive(
  self : Switch,
  port : Int32,
  frame : FixedArray[Byte],
  length : Int32,
  now : Int64,
) -> Plan {
  guard port >= 1 && port <= 5 else { return blocked }
  guard length >= 14 && length <= frame.length() else {
    return self.reject(port - 1)
  }
  let kind = word(frame, 12)
  let tci = if kind == 0x8100 {
    guard length >= 18 && length <= 1518 else { return self.reject(port - 1) }
    let inner = word(frame, 16)
    if inner == 0x8100 || inner == 0x88a8 {
      return self.reject(port - 1)
    }
    word(frame, 14)
  } else {
    if kind == 0x88a8 || length > 1514 {
      return self.reject(port - 1)
    }
    -1
  }
  let mut src = 0L
  let mut dst = 0L
  for i in 0..<6 {
    src = (src << 8) | frame[i + 6].to_int64()
    dst = (dst << 8) | frame[i].to_int64()
  }
  self.decide(port, src, dst, now, tci, length)
}

///|
/// Write the selected copy into a separate buffer. Return zero for a
/// filtered port or insufficient space. Preserve PCP and DEI on trunks.
pub fn Plan::render(
  self : Plan,
  port : Int32,
  frame : FixedArray[Byte],
  out : FixedArray[Byte],
) -> Int32 {
  guard port >= 1 && port <= 5 && frame.length() >= self.length else {
    return 0
  }
  let bit = 1 << (port - 1)
  guard (self.mask & bit) != 0 else { return 0 }
  let add = if (self.tagged & bit) == 0 { 0 } else { 4 }
  let size = self.length - self.skip + add
  guard out.length() >= padded(size) else { return 0 }
  for i in 0..<12 {
    out[i] = frame[i]
  }
  if add != 0 {
    out[12] = b'\x81'
    out[13] = b'\x00'
    out[14] = (self.tci >> 8).to_byte()
    out[15] = self.tci.to_byte()
  }
  for i in (12 + add)..<size {
    out[i] = frame[i - add + self.skip]
  }
  for i in size..<padded(size) {
    out[i] = b'\x00'
  }
  padded(size)
}
