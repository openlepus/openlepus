///|
#derive(Eq)
priv struct Network {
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
  flags: 3,
  host: 1,
  first: 100,
  last: 103,
  lifetime: 60,
  vlan: 1,
  name: "openlepus",
}

///|
fn ip(host : Int32) -> UInt32 {
  0xc0000200U + host.reinterpret_as_uint()
}

///|
fn address_bytes(host : Int32) -> Bytes {
  b"\xc0\x00\x02" + Bytes::make(1, host.to_byte())
}

///|
fn Network::pool(self : Network) -> @dhcp.Pool {
  {
    network: {
      server_id: ip(self.host),
      mask: 0xffffff00U,
      router: 0U,
      dns: if (self.flags & 2) != 0 {
        ip(self.host)
      } else {
        0U
      },
    },
    first: ip(self.first),
    last: ip(self.last),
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
let services : Services = {
  config: defaults,
  active: 1,
  engine: @dhcp.Engine::start(
    @dhcp.Store::new(Lan, 8).unwrap(),
    defaults.pool(),
    0UL,
  ).unwrap(),
  client: None,
  peer: b"",
  action: ClientIdle,
}

///|
fn decode_network(data : FixedArray[Byte], at : Int32) -> Network? {
  let flags = data[at].to_int()
  let host = data[at + 1].to_int()
  let first = data[at + 2].to_int()
  let last = data[at + 3].to_int()
  let n = data[at + 4].to_int()
  let lifetime = word(data, at + 5)
  let vlan = word(data, at + 7)
  guard flags <= 6 &&
    (flags & 5) != 5 &&
    host > 0 &&
    host < 255 &&
    first > 0 &&
    last < 255 &&
    first <= last &&
    last - first < 8 &&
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
  Some({ flags, host, first, last, lifetime, vlan, name, })
}

///|
fn encode_network(data : FixedArray[Byte], at : Int32, cfg : Network) -> Unit {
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
fn configure_network(cfg : Network, now : Int64) -> Bool {
  if cfg == services.config {
    return true
  }
  let time = now.reinterpret_as_uint64()
  ignore(services.engine.tick(time / 1000UL))
  guard services.engine.replace(cfg.pool(), time / 1000UL) is Some(next) else {
    return false
  }
  services.config = cfg
  services.engine = next
  services.action = ClientIdle
  services.client = None
  services.active = cfg.host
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
  encode_network(state, 964, services.config)
  state[983] = services.active.to_byte()
  for i in 984..<1080 {
    state[i] = 0
  }
  let time = now.reinterpret_as_uint64() / 1000UL
  ignore(services.engine.tick(time))
  if services.engine.snapshot() is Some(view) {
    for i, lease in view.leases {
      let at = 984 + 12 * i
      store32(state, at, lease.address.reinterpret_as_int())
      for j in 0..<6 {
        state[at + 4 + j] = lease.chaddr[j]
      }
      store16(state, at + 10, (lease.expires_at - time).to_int())
    }
  }
}

///|
fn image(generation : Int32) -> FixedArray[Byte] {
  let data = FixedArray::make(144, b'\x00')
  let ports = bridge.record(generation)
  for i in 0..<116 {
    data[i] = ports[i]
  }
  data[3] = 2
  encode_network(data, 116, services.config)
  store32(data, 136, checksum(data, 136))
  store32(data, 140, 0x53415645)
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
  if data[3] == 1 {
    for i in 116..<144 {
      if data[i] != 255 {
        return 0
      }
    }
    guard record_generation(port_image(data)) > 0 else { return 0 }
    encode_network(data, 116, defaults)
  } else {
    guard data[3] == 2 &&
      load32(data, 140) == 0x53415645 &&
      checksum(data, 136) == load32(data, 136) &&
      decode_network(data, 116) is Some(_) else {
      return 0
    }
  }
  record_generation(port_image(data))
}

///|
fn restore_image(data : FixedArray[Byte], now : Int64) -> Bool {
  guard decode_network(data, 116) is Some(cfg) else { return false }
  configure_network(cfg, now) && bridge.restore(port_image(data))
}

///|
pub fn lan_address() -> Int32 {
  services.active
}

///|
pub fn lan_vlan() -> Int32 {
  services.config.vlan
}

///|
pub fn lan_allowed(port : Int32) -> Bool {
  port >= 1 &&
  port <= 5 &&
  bridge.ports[port - 1].enabled &&
  bridge.ports[port - 1].pvid == services.config.vlan
}

///|
pub fn lan_name(i : Int32) -> Int32 {
  if i >= 0 && i < services.config.name.length() {
    services.config.name[i].to_int()
  } else {
    0
  }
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
      services.active = 0
      let next = @dhcp.ClientMachine::start(
        server_mac,
        now.to_int().reinterpret_as_uint(),
        now,
      ).unwrap()
      services.client = Some(next)
      services.action = next.outbound()
    }
    ClientApply(grant) => {
      let host = (grant.address & 255U).reinterpret_as_int()
      let valid = grant.address == ip(host) &&
        host > 0 &&
        host < 255 &&
        grant.reply.mask == Some(0xffffff00U)
      if valid {
        services.active = host
      }
      let next = machine.applied(valid, now)
      if !valid {
        handle_action(machine, ClientWithdraw, now)
      } else {
        handle_action(machine, next, now)
      }
    }
    ClientSend(_, _, _) => services.action = action
  }
}

///|
fn receive_client(
  machine : @dhcp.ClientMachine,
  frame : Bytes,
  now : Int64,
) -> Unit {
  let current = if services.active == 0 {
    None
  } else {
    Some(ip(services.active))
  }
  guard @dhcp.parse_client_ipv4(frame[14:], current~) is Some(reply) else {
    return
  }
  let time = now.reinterpret_as_uint64()
  let action = machine.receive(reply, time)
  if action is ClientApply(_) {
    services.peer = Bytes::makei(6, i => frame[6 + i])
  }
  handle_action(machine, action, time)
}

///|
/// The first physical port is the lab uplink. Never send a client packet
/// through another VLAN or the independent recovery adapter.
pub fn client_poll(now : Int64) -> Int32 {
  guard services.client is Some(machine) else { return 0 }
  let time = now.reinterpret_as_uint64()
  handle_action(
    machine,
    machine.tick(time, now.to_int().reinterpret_as_uint()),
    time,
  )
  guard lan_allowed(1) &&
    services.action is ClientSend(xid, phase, dest) &&
    @dhcp.encode_client(server_mac, xid, phase) is Some(body) else {
    return 0
  }
  let dst = if dest is Some(_) { services.peer } else { Bytes::make(6, 255) }
  let src = if phase is (ClientRenew(_) | ClientRebind(_)) {
    address_bytes(services.active)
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
  let check = 65535 - internet_sum(head[:], internet_sum(pair[:], 0))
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
pub fn client_sent(now : Int64) -> Unit {
  if services.client is Some(machine) &&
    machine.sent(now.reinterpret_as_uint64()) {
    services.action = ClientIdle
  }
}
