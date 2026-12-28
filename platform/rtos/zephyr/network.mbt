///|
#derive(Eq)
priv struct Network {
  prefix : Int32
  flags : Int32
  host : Int32
  first : Int32
  last : Int32
  lifetime : Int32
  vlan : Int32
  name : String
}

///|
let defaults : Network = {
  prefix: 0xc00002,
  flags: 3,
  host: 1,
  first: 100,
  last: 103,
  lifetime: 60,
  vlan: 1,
  name: "openlepus",
}

///|
fn initial(slot : Int32) -> Network {
  if slot == 0 {
    defaults
  } else {
    let id = slot * 10
    {
      ..defaults,
      flags: 27,
      vlan: id,
      prefix: 0xc0a800 + id,
      last: 199,
      name: "vlan" + id.to_string(),
    }
  }
}

///|
fn Network::enabled(self : Network) -> Bool {
  (self.flags & 16) == 0
}

///|
fn Network::ip(self : Network, host : Int32) -> UInt32 {
  ((self.prefix << 8) | host).reinterpret_as_uint()
}

///|
fn Network::bytes(self : Network, host : Int32) -> Bytes {
  Bytes::from_array([
    (self.prefix >> 16).to_byte(),
    (self.prefix >> 8).to_byte(),
    self.prefix.to_byte(),
    host.to_byte(),
  ])
}

///|
fn Network::on_link(self : Network, frame : Bytes) -> Bool {
  frame[26] == (self.prefix >> 16).to_byte() &&
  frame[27] == (self.prefix >> 8).to_byte() &&
  frame[28] == self.prefix.to_byte() &&
  frame[29] > 0 &&
  frame[29] < 255
}

///|
fn Network::pool(self : Network) -> @dhcp.Pool {
  {
    network: {
      server_id: self.ip(self.host),
      mask: 0xffffff00U,
      router: 0U,
      dns: if (self.flags & 2) != 0 {
        self.ip(self.host)
      } else {
        0U
      },
    },
    first: self.ip(self.first),
    last: self.ip(self.last),
    lease_seconds: self.lifetime.reinterpret_as_uint(),
  }
}

///|
priv struct Services {
  mut config : Network
  mut active : Int32
  mut engine : @dhcp.Engine
  mut client : @dhcp.ClientMachine?
  mut peer : Bytes
  mut action : @dhcp.ClientAction
}

///|
fn new_services(cfg : Network) -> Services {
  {
    config: cfg,
    active: if cfg.enabled() {
      cfg.host
    } else {
      0
    },
    engine: @dhcp.Engine::start(
      @dhcp.Store::new(Lan, 100).unwrap(),
      cfg.pool(),
      0UL,
    ).unwrap(),
    client: None,
    peer: b"",
    action: ClientIdle,
  }
}

///|
let profiles : FixedArray[Services] = FixedArray::makei(4, i => {
  new_services(initial(i))
})

///|
/// Never move leases between VLANs. Keep the previous scope alive until
/// confirmation so that reverting a VLAN or prefix edit restores its leases.
priv struct Backup {
  mut val : (Int32, Services)?
}

///|
let displaced : Backup = { val: None, }

///|
fn decode_network(data : FixedArray[Byte], at : Int32) -> Network? {
  let flags = data[at].to_int()
  let host = data[at + 1].to_int()
  let first = data[at + 2].to_int()
  let last = data[at + 3].to_int()
  let n = data[at + 4].to_int()
  let lifetime = word(data, at + 5)
  let vlan = word(data, at + 7)
  let prefix = (word(data, at + 19) << 8) | data[at + 21].to_int()
  guard (
      prefix == 0xc00002 ||
      prefix >> 8 == 0xc0a8 ||
      prefix >> 16 == 10 ||
      prefix >> 12 == 0xac1
    ) &&
    prefix != 0x0a0002 &&
    flags < 32 &&
    (flags & 5) != 5 &&
    host > 0 &&
    host < 255 &&
    first > 0 &&
    last < 255 &&
    first <= last &&
    last - first < 100 &&
    (host < first || host > last) &&
    n >= 1 &&
    n <= 10 &&
    lifetime >= 8 &&
    vlan >= 1 &&
    vlan <= 4094 else {
    return None
  }
  let mut name = ""
  for i in 0..<10 {
    let b = data[at + 9 + i]
    if i < n {
      guard (b >= b'a' && b <= b'z') ||
        (b >= b'0' && b <= b'9') ||
        (b == b'-' && i > 0 && i < n - 1) else {
        return None
      }
      name += b.to_char().to_string()
    } else if b != 0 {
      return None
    }
  }
  Some({ prefix, flags, host, first, last, lifetime, vlan, name, })
}

///|
fn encode_network(data : FixedArray[Byte], at : Int32, cfg : Network) -> Unit {
  store16(data, at + 19, cfg.prefix >> 8)
  data[at + 21] = cfg.prefix.to_byte()
  data[at] = cfg.flags.to_byte()
  data[at + 1] = cfg.host.to_byte()
  data[at + 2] = cfg.first.to_byte()
  data[at + 3] = cfg.last.to_byte()
  data[at + 4] = cfg.name.length().to_byte()
  store16(data, at + 5, cfg.lifetime)
  store16(data, at + 7, cfg.vlan)
  for i in 0..<10 {
    data[at + 9 + i] = if i < cfg.name.length() {
      cfg.name[i].to_byte()
    } else {
      0
    }
  }
}

///|
fn compatible(slot : Int32, a : Network, b : Network) -> Bool {
  if (a.flags & 4) != 0 && (slot != 0 || a.prefix != 0xc00002 || !a.enabled()) {
    return false
  }
  !a.enabled() || !b.enabled() || (a.vlan != b.vlan && a.prefix != b.prefix)
}

///|
fn configure_network(slot : Int32, cfg : Network, now : Int64) -> Bool {
  let old = profiles[slot]
  if cfg == old.config {
    return true
  }
  if displaced.val is Some((id, previous)) &&
    id == slot &&
    previous.config == cfg {
    profiles[slot] = previous
    displaced.val = None
    return true
  }
  let time = now.reinterpret_as_uint64()
  if old.config.vlan != cfg.vlan || old.config.prefix != cfg.prefix {
    displaced.val = Some((slot, old))
    profiles[slot] = new_services(cfg)
  } else {
    ignore(old.engine.tick(time / 1000UL))
    guard old.engine.replace(cfg.pool(), time / 1000UL) is Some(next) else {
      return false
    }
    old.engine = next
  }
  let services = profiles[slot]
  services.config = cfg
  services.action = ClientIdle
  services.client = None
  services.active = if cfg.enabled() { cfg.host } else { 0 }
  if (cfg.flags & 4) != 0 {
    services.active = 0
    let machine = @dhcp.ClientMachine::start(
      server_mac,
      version.revision.reinterpret_as_uint(),
      time,
    ).unwrap()
    services.client = Some(machine)
    services.action = machine.outbound()
  }
  true
}

///|
fn network_snapshot(now : Int64) -> Unit {
  let time = now.reinterpret_as_uint64() / 1000UL
  for slot, services in profiles {
    let base = 964 + 1224 * slot
    encode_network(state, base, services.config)
    // Keep the active host at its original P9 offset.
    store16(state, base + 20, services.config.prefix >> 8)
    state[base + 22] = services.config.prefix.to_byte()
    state[base + 19] = services.active.to_byte()
    for i in (base + 24)..<(base + 1224) {
      state[i] = 0
    }
    ignore(services.engine.tick(time))
    if services.engine.snapshot() is Some(view) {
      for i, lease in view.leases {
        let at = base + 24 + 12 * i
        store32(state, at, lease.address.reinterpret_as_int())
        for j in 0..<6 {
          state[at + 4 + j] = lease.chaddr[j]
        }
        store16(state, at + 10, (lease.expires_at - time).to_int())
      }
    }
  }
}

///|
fn image(generation : Int32) -> FixedArray[Byte] {
  let data = FixedArray::make(212, b'\x00')
  let ports = bridge.record(generation)
  for i in 0..<116 {
    data[i] = ports[i]
  }
  data[3] = 3
  for i, service in profiles {
    encode_network(data, 116 + 22 * i, service.config)
  }
  store32(data, 204, checksum(data, 204))
  store32(data, 208, 0x53415645)
  data
}

///|
fn port_image(data : FixedArray[Byte]) -> FixedArray[Byte] {
  let ports = FixedArray::make(116, b'\x00')
  for i in 0..<116 {
    ports[i] = data[i]
  }
  ports[3] = 1
  ports
}

///|
fn image_generation(data : FixedArray[Byte]) -> Int32 {
  guard record_generation(port_image(data)) > 0 else { return 0 }
  match data[3] {
    1 | 2 => {
      let start = if data[3] == 1 { 116 } else { 144 }
      for i in start..<212 {
        if data[i] != 255 {
          return 0
        }
      }
      if data[3] == 2 {
        guard load32(data, 140) == 0x53415645 &&
          checksum(data, 136) == load32(data, 136) else {
          return 0
        }
        store16(data, 135, 0xc000)
        data[137] = 2
      } else {
        encode_network(data, 116, defaults)
      }
      for i in 1..<4 {
        encode_network(data, 116 + 22 * i, initial(i))
      }
    }
    3 => {
      guard load32(data, 208) == 0x53415645 &&
        checksum(data, 204) == load32(data, 204) else {
        return 0
      }
    }
    _ => return 0
  }
  let configs : Array[Network] = []
  for i in 0..<4 {
    guard decode_network(data, 116 + 22 * i) is Some(cfg) else { return 0 }
    configs.push(cfg)
  }
  for i, cfg in configs {
    for j, other in configs {
      if i != j && !compatible(i, cfg, other) {
        return 0
      }
    }
  }
  load32(data, 4)
}

///|
fn restore_image(data : FixedArray[Byte], now : Int64) -> Bool {
  for i in 0..<4 {
    guard decode_network(data, 116 + 22 * i) is Some(cfg) &&
      configure_network(i, cfg, now) else {
      return false
    }
  }
  displaced.val = None
  bridge.restore(port_image(data))
}

///|
fn lan_address(slot : Int32) -> Int32 {
  let s = profiles[slot]
  if s.active == 0 || (s.config.flags & 8) != 0 {
    0
  } else {
    s.config.ip(s.active).reinterpret_as_int()
  }
}

///|
fn lan_vlan(slot : Int32) -> Int32 {
  profiles[slot].config.vlan
}

///|
fn lan_allowed(slot : Int32, port : Int32, tagged : Int32) -> Bool {
  guard port >= 1 && port <= 5 else { return false }
  let p = bridge.ports[port - 1]
  let id = lan_vlan(slot)
  p.enabled &&
  (if tagged != 0 {
    p.trunk && (bridge.members[id].to_int() & (1 << (port - 1))) != 0
  } else {
    p.pvid == id
  })
}

///|
// The HTTP adapter copies one bounded Host while holding switch_lock.
let host_name : FixedArray[Byte] = FixedArray::make(15, 0)

///|
fn accepts_host(receiving_ip : UInt32, length : Int32) -> Int32 {
  for slot in 0..<4 {
    if receiving_ip == 0 ||
      lan_address(slot).reinterpret_as_uint() != receiving_ip ||
      !lan_ready(slot) {
      continue
    }
    guard length <= host_name.length() else { return 0 }
    let ip = "\{receiving_ip >> 24}.\{(receiving_ip >> 16) & 255U}.\{(receiving_ip >> 8) & 255U}.\{receiving_ip & 255U}"
    let mut numeric = length == ip.length()
    for i in 0..<length {
      numeric = numeric && host_name[i].to_int() == ip[i].to_int()
    }
    if numeric {
      return 1
    }
    let expected = profiles[slot].config.name + ".test"
    guard length == expected.length() else { return 0 }
    for i in 0..<length {
      let c = host_name[i].to_int()
      let lower = if c >= 65 && c <= 90 { c + 32 } else { c }
      if lower != expected[i].to_int() {
        return 0
      }
    }
    return 1
  }
  0
}

///|
fn handle_action(
  machine : @dhcp.ClientMachine,
  action : @dhcp.ClientAction,
  now : UInt64,
) -> Unit {
  match action {
    ClientIdle => ()
    ClientWithdraw => {
      profiles[0].active = 0
      let next = @dhcp.ClientMachine::start(
        server_mac,
        now.to_int().reinterpret_as_uint(),
        now,
      ).unwrap()
      profiles[0].client = Some(next)
      profiles[0].action = next.outbound()
    }
    ClientApply(grant) => {
      let host = (grant.address & 255U).reinterpret_as_int()
      let valid = grant.address == defaults.ip(host) &&
        host > 0 &&
        host < 255 &&
        grant.reply.mask == Some(0xffffff00U)
      if valid {
        profiles[0].active = host
      }
      let next = machine.applied(valid, now)
      if !valid {
        handle_action(machine, ClientWithdraw, now)
      } else {
        handle_action(machine, next, now)
      }
    }
    ClientSend(_, _, _) => profiles[0].action = action
  }
}

///|
fn receive_client(
  machine : @dhcp.ClientMachine,
  frame : Bytes,
  now : Int64,
) -> Unit {
  let current = if profiles[0].active == 0 {
    None
  } else {
    Some(defaults.ip(profiles[0].active))
  }
  guard @dhcp.parse_client_ipv4(frame[14:], current~) is Some(reply) else {
    return
  }
  let time = now.reinterpret_as_uint64()
  let action = machine.receive(reply, time)
  if action is ClientApply(_) {
    profiles[0].peer = Bytes::makei(6, i => frame[6 + i])
  }
  handle_action(machine, action, time)
}

///|
/// The first physical port is the lab uplink. Never send a client packet
/// through another VLAN or the independent recovery adapter.
fn client_poll(now : Int64) -> Int32 {
  guard profiles[0].client is Some(machine) else { return 0 }
  let time = now.reinterpret_as_uint64()
  handle_action(
    machine,
    machine.tick(time, now.to_int().reinterpret_as_uint()),
    time,
  )
  guard lan_allowed(0, 1, 0) &&
    profiles[0].action is ClientSend(xid, phase, dest) &&
    @dhcp.encode_client(server_mac, xid, phase) is Some(body) else {
    return 0
  }
  let dst = if dest is Some(_) { profiles[0].peer } else { Bytes::make(6, 255) }
  let src = if phase is (ClientRenew(_) | ClientRebind(_)) {
    defaults.bytes(profiles[0].active)
  } else {
    Bytes::make(4, 0)
  }
  let target = match dest {
    Some(n) => Bytes::makei(4, i => (n >> (24 - 8 * i)).to_byte())
    None => Bytes::make(4, 255)
  }
  let head = b"\x45\x00" +
    net16(body.length() + 28) +
    b"\x00\x00\x00\x00\x40\x11"
  let pair = src + target
  let check = 65535 - @packet.sum_words(head[:], @packet.sum_words(pair[:], 0))
  let frame = dst +
    server_mac +
    b"\x08\x00" +
    head +
    net16(check) +
    pair +
    b"\x00\x44\x00\x43" +
    net16(body.length() + 8) +
    b"\x00\x00" +
    body
  for i in 0..<frame.length() {
    outgoing[i] = frame[i]
  }
  frame.length()
}

///|
fn client_sent(now : Int64) -> Unit {
  if profiles[0].client is Some(machine) &&
    machine.sent(now.reinterpret_as_uint64()) {
    profiles[0].action = ClientIdle
  }
}

///|
fn awaiting_client(slot : Int32) -> Bool {
  profiles[slot].client is Some(_) && profiles[slot].active == 0
}

///|
// Protected by switch_lock. A failed address installation stays retryable.
let applied_ip : FixedArray[Int32] = FixedArray::make(4, 0)

///|
let applied_vlan : FixedArray[Int32] = FixedArray::make(4, 0)

///|
extern "C" fn lan_update(
  slot : Int32,
  address : Int32,
  invalidate : Bool,
  access : Int32,
  tagged : Int32,
) -> Int32 = "lan_update"

///|
fn lan_sync() -> Unit {
  for i in 0..<4 {
    let mut access = 0
    let mut tagged = 0
    for port in 1..<=5 {
      if lan_allowed(i, port, 0) {
        access = access | (1 << port)
      }
      if lan_allowed(i, port, 1) {
        tagged = tagged | (1 << port)
      }
    }
    let ip = lan_address(i)
    let vlan = lan_vlan(i)
    applied_ip[i] = lan_update(
      i,
      ip,
      applied_ip[i] != ip || applied_vlan[i] != vlan,
      access,
      tagged,
    )
    applied_vlan[i] = vlan
  }
}

///|
#borrow(data)
extern "C" fn lan_send(data : FixedArray[Byte], length : Int32) -> Int64 = "lan_send"

///|
fn switch_tick(now : Int64) -> Unit {
  expire(now)
  let length = client_poll(now)
  if length > 0 {
    let sent = lan_send(outgoing, length)
    if sent >= 0L {
      client_sent(sent)
    }
  }
  lan_sync()
}
