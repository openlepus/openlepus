///|
let lan_channel : Ref[Int32?] = Ref(None)

///|
/// Set only for an admitted controller or wired worker with a private PID 1 peer.
pub fn supervised_lan() -> Int32? {
  lan_channel.val
}

///|
/// The native pilot admits one wired subnet on the virt guest. Only numeric
/// addresses and a complete bounded reservation list cross the PID 1 socket.
#derive(Eq, Debug)
pub(all) struct DhcpPlan {
  interface : String
  address : String
  mask : String
  first : String
  last : String
  reservations : Array[@model.AddressReservation]
}

///|
#derive(Eq, Debug)
pub(all) enum Endpoint {
  Https
  Clock
}

///|
#derive(Eq, Debug)
pub(all) enum EndpointAction {
  Start(String)
  Stop
  Inspect
  Replace(Int64, Int32)
  SetTime(Int64, Int32, Array[String])
  Ready(Int32)
}

///|
#derive(Eq, Debug)
pub(all) enum NativeMessage {
  Endpoint(Int64, Endpoint, EndpointAction)
  Apply(Int64, DhcpPlan)
  Serve(Int64, DnsPlan)
  InstallDns(Int64, Int64, Int32, ResolverSnapshot)
  SnapshotDns(Int64)
  StalledDns(Int64, Int32)
  DisableDns(Int64)
  Resolved(Int64, Int32, ResolverSnapshot)
  Disable(Int64)
  Observed(Int64, Int32)
  Idle
  Closed
}

///|
fn ip_word(text : String) -> Int64? {
  guard @model.ipv4_bytes(text) is Some(bytes) else { return None }
  let mut value = 0L
  for b in bytes {
    value = (value << 8) | b.to_int().to_int64()
  }
  Some(value)
}

///|
fn dotted(value : Int64) -> String {
  [24, 16, 8, 0].map(shift => ((value >> shift) & 255L).to_string()).join(".")
}

///|
fn mac_text(value : Int64) -> String {
  [40, 32, 24, 16, 8, 0]
  .map(shift => {
    let part = ((value >> shift) & 255L).to_string(radix=16)
    if part.length() == 1 {
      "0" + part
    } else {
      part
    }
  })
  .join(":")
}

///|
/// Word 0 identifies the operation. Word 1 belongs to this socket only.
/// A disable has no pool. An apply always has a count, including zero.
pub fn NativeMessage::send(self : NativeMessage, fd : Int32) -> Bool {
  match self {
    Endpoint(g, role, action) => {
      guard g > 0L else { return false }
      let tag = match role {
        Https => 9L
        Clock => 10L
      }
      match action {
        Start(address) => {
          guard ip_word(address) is Some(ip) else { return false }
          send_frame(fd, [tag, g, 1L, ip])
        }
        Stop => send_frame(fd, [tag, g, 2L])
        Inspect => send_frame(fd, [tag, g, 3L])
        Replace(token, pid) =>
          token > 0L &&
          token < g &&
          pid > 1 &&
          send_frame(fd, [tag, g, 4L, token, pid.to_int64()])
        SetTime(token, pid, sources) => {
          guard role == Clock &&
            token > 0L &&
            token < g &&
            pid > 1 &&
            valid_sources(sources) else {
            return false
          }
          let words = FixedArray::make(5 + sources.length(), 0L)
          words[0] = tag
          words[1] = g
          words[2] = 6L
          words[3] = token
          words[4] = pid.to_int64()
          for i, ip in sources {
            guard ip_word(ip) is Some(word) else { return false }
            words[5 + i] = word
          }
          send_frame(fd, words)
        }
        Ready(pid) =>
          (pid == 0 || pid > 1) && send_frame(fd, [tag, g, 5L, pid.to_int64()])
      }
    }
    Serve(g, plan) => {
      guard g > 0L &&
        plan.subnet == Lan &&
        plan.interface == "eth0" &&
        plan.wan == Some("eth1") &&
        !plan.lab &&
        ip_word(plan.address) is Some(address) else {
        return false
      }
      match plan.resolver {
        Static(ip) =>
          ip_word(ip) is Some(upstream) &&
          send_frame(fd, [4L, g, address, upstream])
        FromLease => send_frame(fd, [11L, g, address])
        LocalOnly => false
      }
    }
    StalledDns(g, pid) =>
      g > 0L && pid > 1 && send_frame(fd, [8L, g, pid.to_int64()])
    SnapshotDns(g) => g > 0L && send_frame(fd, [7L, g])
    DisableDns(g) => g > 0L && send_frame(fd, [5L, g])
    Resolved(g, pid, snapshot) | InstallDns(g, _, pid, snapshot) => {
      guard g > 0L && pid > 1 else { return false }
      let frame = snapshot.frame() catch { _ => return false }
      // Keep the same two network-order slots as the pipe transport.
      let mut addresses = 0L
      for byte in frame[8:] {
        addresses = (addresses << 8) | byte.to_int64()
      }
      let generation = snapshot.generation.reinterpret_as_int64()
      if self is InstallDns(_, token, _, _) {
        return token > 0L &&
          token < g &&
          send_frame(fd, [12L, g, pid.to_int64(), generation, addresses, token])
      }
      send_frame(fd, [6L, g, pid.to_int64(), generation, addresses])
    }
    Disable(g) => g > 0L && send_frame(fd, [1L, g])
    Observed(g, pid) =>
      g > 0L && (pid == 0 || pid > 1) && send_frame(fd, [2L, g, pid.to_int64()])
    Apply(g, plan) => {
      let n = plan.reservations.length()
      guard g > 0L && n <= @model.MAX_RESERVATIONS && plan.interface == "eth0" else {
        return false
      }
      let words = FixedArray::make(8 + 2 * n, 0L)
      words[0] = 3L
      words[1] = g
      words[2] = 1L // eth0, the only allowed LAN
      words[3] = n.to_int64()
      for i, ip in [plan.address, plan.mask, plan.first, plan.last] {
        guard ip_word(ip) is Some(word) else { return false }
        words[4 + i] = word
      }
      for i, entry in plan.reservations {
        guard @model.mac_address(entry.mac) is Some(mac) &&
          ip_word(entry.address) is Some(ip) else {
          return false
        }
        words[8 + 2 * i] = @string.parse_int64(
          mac.replace_all(old=":", new=""),
          radix=16,
        ) catch {
          _ => return false
        }
        words[9 + 2 * i] = ip
      }
      send_frame(fd, words)
    }
    Idle | Closed => false
  }
}

///|
pub fn NativeMessage::receive(fd : Int32) -> NativeMessage {
  let words = FixedArray::make(8 + 2 * @model.MAX_RESERVATIONS, 0L)
  let size = receive_packet(
    fd,
    words,
    words.length().to_uint64() * 8UL,
    MSG_DONTWAIT | MSG_TRUNC,
  )
  if size < 0L && receive_idle() {
    return Idle
  }
  let g = words[1]
  guard g > 0L else { return Closed }
  if words[0] is (9L | 10L) {
    let role : Endpoint = if words[0] == 9L { Https } else { Clock }
    let action : EndpointAction = match (words[2], size) {
      (1L, 32L) if words[3] is (0L..<=4294967295L) => Start(dotted(words[3]))
      (2L, 24L) => Stop
      (3L, 24L) => Inspect
      (4L, 40L) if words[3] > 0L &&
        words[3] < g &&
        words[4] is (2L..<=2147483647L) => Replace(words[3], words[4].to_int())
      (6L, 40L | 48L | 56L | 64L | 72L) if role == Clock &&
        words[3] > 0L &&
        words[3] < g &&
        words[4] is (2L..<=2147483647L) => {
        let addresses = []
        for i in 5..<(size / 8L).to_int() {
          guard words[i] is (0L..<=4294967295L) else { return Closed }
          addresses.push(dotted(words[i]))
        }
        guard valid_sources(addresses) else { return Closed }
        SetTime(words[3], words[4].to_int(), addresses)
      }
      (5L, 32L) if words[3] is (0L | 2L..<=2147483647L) =>
        Ready(words[3].to_int())
      _ => return Closed
    }
    return Endpoint(g, role, action)
  }
  match (words[0], size) {
    (4L, 32L) | (11L, 24L) if words[2] is (0L..<=4294967295L) &&
      (words[0] == 11L || words[3] is (0L..<=4294967295L)) =>
      Serve(g, {
        subnet: Lan,
        interface: "eth0",
        address: dotted(words[2]),
        lab: false,
        resolver: if words[0] == 11L {
          FromLease
        } else {
          Static(dotted(words[3]))
        },
        wan: Some("eth1"),
      })
    (8L, 24L) if words[2] is (2L..<=2147483647L) =>
      StalledDns(g, words[2].to_int())
    (7L, 16L) => SnapshotDns(g)
    (5L, 16L) => DisableDns(g)
    (6L, 40L) | (12L, 48L) if words[2] is (2L..<=2147483647L) => {
      let generation = words[3].reinterpret_as_uint64()
      let frame = generation.to_be_bytes() +
        words[4].reinterpret_as_uint64().to_be_bytes()
      let pair = Resolvers::decode(frame, generation) catch {
        _ => return Closed
      }
      let snapshot : ResolverSnapshot = { generation, pair, }
      if words[0] == 12L {
        guard words[5] > 0L && words[5] < g else { return Closed }
        InstallDns(g, words[5], words[2].to_int(), snapshot)
      } else {
        Resolved(g, words[2].to_int(), snapshot)
      }
    }
    (1L, 16L) => Disable(g)
    (2L, 24L) if words[2] is (0L | 2L..<=2147483647L) =>
      Observed(g, words[2].to_int())
    (3L, _) => {
      guard words[2] == 1L &&
        words[3] >= 0L &&
        words[3] <= @model.MAX_RESERVATIONS.to_int64() &&
        size == 64L + 16L * words[3] else {
        return Closed
      }
      for i in 4..<8 {
        guard words[i] is (0L..<=4294967295L) else { return Closed }
      }
      let reservations = []
      for i in 0..<words[3].to_int() {
        let mac = words[8 + 2 * i]
        let ip = words[9 + 2 * i]
        guard mac is (0L..<=281474976710655L) && ip is (0L..<=4294967295L) else {
          return Closed
        }
        reservations.push(@model.AddressReservation::{
          mac: mac_text(mac),
          address: dotted(ip),
        })
      }
      Apply(g, {
        interface: "eth0",
        address: dotted(words[4]),
        mask: dotted(words[5]),
        first: dotted(words[6]),
        last: dotted(words[7]),
        reservations,
      })
    }
    _ => Closed
  }
}

///|
/// An inspection carries only the supervisor sequence. A lease change
/// also carries the worker's next cache generation and both resolver slots.
pub fn inspect_dns(
  fd : Int32,
  sequence : Int64,
  install? : ResolverSnapshot,
) -> Bool {
  guard sequence > 1L else { return false }
  let header = sequence.reinterpret_as_uint64().to_be_bytes()
  let packet = if install is Some(update) {
    header + (update.frame() catch { _ => return false })
  } else {
    header
  }
  control_write(fd, packet) == packet.length().to_int64()
}

///|
/// Signal readiness only after binding, publication and any privilege drop.
pub fn endpoint_ready(role : Endpoint) -> Bool {
  guard supervised_lan() is Some(fd) else { return false }
  NativeMessage::Endpoint(1L, role, Ready(@linux.process_id())).send(fd)
}
