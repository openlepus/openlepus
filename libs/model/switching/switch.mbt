///|
/// Five ports in one broadcast domain. A zero in the port table means
/// unused. Timestamps and the expiry interval use monotonic milliseconds.
struct Switch {
  mac : FixedArray[Int64]
  port : FixedArray[Int32]
  seen : FixedArray[Int64]
  rx : FixedArray[Int64]
  tx : FixedArray[Int64]
  expiry : Int64
}

///|
/// Keep a fixed 64-entry table. A zero interval disables retention.
pub fn Switch::new(expiry_ms~ : Int64) -> Switch {
  {
    mac: FixedArray::make(64, 0L),
    port: FixedArray::make(64, 0),
    seen: FixedArray::make(64, 0L),
    rx: FixedArray::make(5, 0L),
    tx: FixedArray::make(5, 0L),
    expiry: expiry_ms,
  }
}

///|
/// Count admitted ingress frames and requested egress copies, before I/O.
pub fn Switch::counts(self : Switch, port : Int32) -> (Int64, Int64) {
  guard port >= 1 && port <= 5 else { return (0L, 0L) }
  (self.rx[port - 1], self.tx[port - 1])
}

///|
/// MACs are big-endian 48-bit integers. Bit zero of the returned mask
/// selects port one. Callers supply nondecreasing, nonnegative time.
pub fn Switch::forward(
  self : Switch,
  ingress : Int32,
  src : Int64,
  dst : Int64,
  now : Int64,
) -> Int32 {
  guard ingress >= 1 &&
    ingress <= 5 &&
    src > 0L &&
    src <= 0xffffffffffffL &&
    (src & 0x010000000000L) == 0L &&
    dst >= 0L &&
    dst <= 0xffffffffffffL &&
    now >= 0L else {
    return 0
  }
  self.rx[ingress - 1] += 1L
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
  self.mac[slot] = src
  self.port[slot] = ingress
  self.seen[slot] = now
  if src == dst || target == ingress {
    return 0
  }
  let mask = if target == 0 {
    31 ^ (1 << (ingress - 1))
  } else {
    1 << (target - 1)
  }
  for i in 0..<5 {
    if (mask & (1 << i)) != 0 {
      self.tx[i] += 1L
    }
  }
  mask
}
