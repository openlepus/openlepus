///|
pub fn probe(seed : Int32) -> Int32 {
  let size = 1 + (seed & 255)
  let words = FixedArray::make(size, seed)
  words[size - 1] = seed + size
  words[0] + words[size - 1]
}

///|
/// Short expiry for the QEMU lab.
let bridge : Switch = Switch::new(expiry_ms=3000L)

///|
let incoming : FixedArray[Byte] = FixedArray::make(1518, b'\x00')

///|
let outgoing : FixedArray[Byte] = FixedArray::make(1518, b'\x00')

///|
priv struct Pending {
  mut plan : Plan
  mut reply_port : Int32
  mut reply : Bytes
}

///|
let current : Pending = { plan: blocked, reply_port: 0, reply: b"", }

///|
/// The adapter retains both buffers for the lifetime of the guest.
pub fn frame_buffer(output : Int32) -> FixedArray[Byte] {
  if output == 0 {
    incoming
  } else {
    outgoing
  }
}

///|
pub fn egress(port : Int32, length : Int32, now : Int64) -> Int32 {
  current.reply_port = 0
  let index = port - 1
  guard port >= 1 &&
    port <= 5 &&
    length >= 42 &&
    length <= 1514 &&
    bridge.ports[index].enabled &&
    bridge.ports[index].pvid == services.config.vlan &&
    (word(incoming, 12) == 0x0806 || word(incoming, 12) == 0x0800) &&
    (incoming[6] & 1) == 0 else {
    current.plan = bridge.receive(port, incoming, length, now)
    return current.plan.mask
  }
  let frame = Bytes::from_array(incoming[:length])
  let direct = frame[:6].equal_to_bytes(server_mac)
  current.plan = if direct {
    blocked
  } else {
    bridge.receive(port, incoming, length, now)
  }
  guard (direct || frame[:6].equal_to_bytes(b"\xff\xff\xff\xff\xff\xff")) &&
    !frame[6:12].equal_to_bytes(b"\x00\x00\x00\x00\x00\x00") &&
    !frame[6:12].equal_to_bytes(server_mac) else {
    return current.plan.mask
  }
  if direct {
    bridge.rx[index] += 1L
    bridge.received[index] += length.to_int64()
  }
  if port == 1 &&
    word(incoming, 12) == 0x0800 &&
    services.client is Some(machine) {
    receive_client(machine, frame, now)
  }
  if services.active == 0 {
    return current.plan.mask
  }
  if direct && word(incoming, 12) == 0x0800 && incoming[23] == 6 {
    if incoming[14] == 0x45 &&
      length >= 54 &&
      word(incoming, 36) == 80 &&
      (word(incoming, 20) & 0xbfff) == 0 &&
      frame[30:34].equal_to_bytes(address_bytes(services.active)) &&
      frame[26:29].equal_to_bytes(b"\xc0\x00\x02") &&
      frame[29] > 0 &&
      frame[29] < 255 &&
      frame[29] != services.active.to_byte() {
      return 32
    }
    return 0
  }
  let result = if word(incoming, 12) == 0x0806 {
    arp_answer(frame)
  } else if direct && incoming[14] == 0x45 && word(incoming, 36) == 53 {
    if (services.config.flags & 2) != 0 {
      dns_answer(frame)
    } else {
      None
    }
  } else if (services.config.flags & 1) != 0 {
    services.engine.ethernet(
      (now / 1000L).reinterpret_as_uint64(),
      server_mac,
      frame[:],
    )
  } else {
    None
  }
  guard result is Some(reply) && reply.length() <= outgoing.length() else {
    return current.plan.mask
  }
  current.reply = reply
  current.reply_port = port
  bridge.tx[index] += 1L
  bridge.sent[index] += reply.length().to_int64()
  current.plan.mask | (1 << index)
}

///|
pub fn emit_frame(port : Int32) -> Int32 {
  if port == current.reply_port {
    for i in 0..<current.reply.length() {
      outgoing[i] = current.reply[i]
    }
    return current.reply.length()
  }
  current.plan.render(port, incoming, outgoing)
}

///|
/// UART fixture profiles, applied between frames.
pub fn profile(command : Int32) -> Bool {
  if pending() {
    return false
  }
  version.revision += 1
  match command.to_byte() {
    b'V' =>
      bridge.configure(1, Access(10), enabled=true, isolated=false) &&
      bridge.configure(2, Access(10), enabled=true, isolated=false) &&
      bridge.configure(3, Access(20), enabled=true, isolated=false) &&
      bridge.configure(4, Trunk(10, [20]), enabled=true, isolated=false) &&
      bridge.configure(5, Trunk(0, [10, 20]), enabled=true, isolated=false)
    b'I' =>
      bridge.configure(1, Access(10), enabled=true, isolated=true) &&
      bridge.configure(2, Access(10), enabled=true, isolated=true)
    b'D' | b'E' => bridge.set_enabled(2, command.to_byte() == b'E')
    _ => false
  }
}

///|
pub fn count(port : Int32, field : Int32) -> Int64 {
  let (rx, tx) = bridge.counts(port)
  let (received, sent, drops) = bridge.traffic(port)
  match field {
    0 => rx
    1 => tx
    2 => received
    3 => sent
    _ => drops
  }
}

///|
/// Management and forwarding share the switch lock. The fixed lab wire
/// format is big endian. Each of five rows reserves eight tagged VIDs.
let state : FixedArray[Byte] = FixedArray::make(1080, b'\x00')

///|
let edit : FixedArray[Byte] = FixedArray::make(24, b'\x00')

///|
priv struct Generation {
  mut revision : Int32
}

///|
let version : Generation = { revision: 1, }

///|
fn put(offset : Int32, value : Int32) -> Unit {
  state[offset] = (value >> 8).to_byte()
  state[offset + 1] = value.to_byte()
}

///|
pub fn management_buffer(write : Int32) -> FixedArray[Byte] {
  if write == 2 {
    return io_buffer
  }
  if write == 1 {
    edit
  } else {
    state
  }
}

///|
pub fn snapshot(now : Int64) -> Unit {
  network_snapshot(now)
  put(0, version.revision >> 16)
  put(2, version.revision)
  for i in 0..<5 {
    let p = bridge.ports[i]
    let row = 4 + i * 64
    put(
      row,
      (if p.trunk { 1 } else { 0 }) +
      (if p.enabled { 2 } else { 0 }) +
      (if p.isolated { 4 } else { 0 }),
    )
    put(row + 2, p.pvid)
    let mut pos = row + 4
    for vid in 1..<4095 {
      if vid != p.pvid &&
        (bridge.members[vid].to_int() & (1 << i)) != 0 &&
        pos < row + 20 {
        put(pos, vid)
        pos += 2
      }
    }
    while pos < row + 24 {
      put(pos, 0)
      pos += 2
    }
    for f in 0..<5 {
      let value = count(i + 1, f)
      for b in 0..<8 {
        state[row + 24 + 8 * f + b] = (value >> ((7 - b) * 8))
          .to_int()
          .to_byte()
      }
    }
  }
  let (_, deadline) = journal.trial.status()
  put(24, if pending() { deadline - seconds(now) } else { 0 })
  put(26, journal.outcome)
  put(152, journal.port)
  put(88, if journal.slot >= 0 { 1 } else { 0 })
  for i in 0..<64 {
    let row = 324 + i * 10
    if bridge.port[i] == 0 || now - bridge.seen[i] >= bridge.expiry {
      for j in 0..<10 {
        state[row + j] = b'\x00'
      }
    } else {
      put(row, bridge.port[i])
      put(row + 2, bridge.vid[i])
      for j in 0..<6 {
        state[row + 4 + j] = (bridge.mac[i] >> ((5 - j) * 8)).to_int().to_byte()
      }
    }
  }
}

///|
extern "C" fn lan_ready() -> Int32 = "lan_ready"

///|
extern "C" fn flash_io(write : Int32, slot : Int32) -> Int32 = "flash_io"

///|
let io_buffer : FixedArray[Byte] = FixedArray::make(144, b'\x00')

///|
priv struct Journal {
  mut slot : Int32
  mut port : Int32
  mut generation : Int32
  mut trial : Trial[FixedArray[Byte]]
  mut outcome : Int32
}

///|
let journal : Journal = {
  slot: -1,
  port: 0,
  generation: 0,
  trial: Confirmed(FixedArray::make(0, b'\x00')),
  outcome: 0,
}

///|
fn pending() -> Bool {
  journal.trial is Pending(_, _, _, _)
}

///|
fn seconds(now : Int64) -> Int32 {
  (now / 1000L).to_int()
}

///|
pub fn recover(nonce : Int32) -> Unit {
  version.revision = nonce
  let best = image(1)
  for slot in 0..<2 {
    if flash_io(0, slot) == 0 {
      continue
    }
    let generation = image_generation(io_buffer)
    if generation > journal.generation {
      for i in 0..<144 {
        best[i] = io_buffer[i]
      }
      journal.generation = generation
      journal.slot = slot
    }
  }
  if journal.slot >= 0 {
    ignore(restore_image(best, 0L))
  }
  journal.trial = Confirmed(best)
}

///|
fn rollback(saved : FixedArray[Byte], now : Int64) -> Unit {
  if restore_image(saved, now) {
    journal.trial = Confirmed(saved)
    journal.outcome = 2
    version.revision += 1
  }
}

///|
pub fn expire(now : Int64) -> Unit {
  if pending() {
    if journal.trial.decide(seconds(now), confirmed=false) is Restore(saved) {
      rollback(saved, now)
    }
  }
}

///|
fn persist(candidate : FixedArray[Byte]) -> Int32 {
  let target = if journal.slot == 0 { 1 } else { 0 }
  for i in 0..<144 {
    io_buffer[i] = candidate[i]
  }
  if flash_io(1, target) == 0 ||
    flash_io(0, target) == 0 ||
    image_generation(io_buffer) != journal.generation + 1 {
    journal.outcome = 3
    return 503
  }
  journal.slot = target
  journal.generation += 1
  journal.trial = Confirmed(candidate)
  journal.outcome = 1
  version.revision += 1
  200
}

///|
pub fn apply_port(now : Int64) -> Int32 {
  guard load32(edit, 0) == version.revision else { return 409 }
  let port = edit[4].to_int()
  if port == 0 {
    guard pending() else { return 409 }
    for i in 6..<24 {
      if edit[i] != b'\x00' {
        return 400
      }
    }
    match edit[5].to_int() {
      1 =>
        match journal.trial.decide(seconds(now), confirmed=true) {
          Persist(candidate) => {
            guard journal.port != 6 ||
              (services.active != 0 && lan_ready() != 0) else {
              return 409
            }
            return persist(candidate)
          }
          _ => return 409
        }
      2 => {
        rollback(journal.trial.saved(), now)
        return 200
      }
      _ => return 400
    }
  }
  guard !pending() && journal.generation < 0x7fffffff else { return 409 }
  if port == 6 {
    guard decode_network(edit, 5) is Some(cfg) else { return 400 }
    let previous = services.config.host
    guard (previous < cfg.first || previous > cfg.last || (cfg.flags & 1) == 0) &&
      configure_network(cfg, now) else {
      return 409
    }
  } else {
    edit[4] = b'\x00'
    guard settings(edit, 4) is Some(s) else { return 400 }
    guard bridge.configure(
      port,
      s.mode,
      enabled=(s.flags & 2) != 0,
      isolated=(s.flags & 4) != 0,
    ) else {
      return 400
    }
  }
  version.revision += 1

  journal.port = port
  journal.trial = journal.trial.begin(
    image(journal.generation + 1),
    deadline=seconds(now) + 16,
    trial_id=if port == 6 { "network" } else { "port" },
  )
  journal.outcome = 0
  200
}

///|
let server_mac : Bytes = b"\x02\x00\x00\x00\x07\x01"

///|
/// Resolve just the lab server address for unicast renewal and release.
fn arp_answer(frame : Bytes) -> Bytes? {
  let sender = Bytes::makei(6, i => frame[6 + i])
  let address = address_bytes(services.active)
  guard frame[14:22].equal_to_bytes(b"\x00\x01\x08\x00\x06\x04\x00\x01") &&
    frame[22:28].equal_to_bytes(sender) &&
    frame[38:42].equal_to_bytes(address) else {
    return None
  }
  Some(
    sender +
    server_mac +
    b"\x08\x06\x00\x01\x08\x00\x06\x04\x00\x02" +
    server_mac +
    address +
    sender +
    Bytes::makei(4, i => frame[28 + i]) +
    Bytes::make(18, 0),
  )
}
