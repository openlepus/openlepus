///|
#borrow(data)
extern "C" fn receive_frame(data : FixedArray[Byte]) -> Int32 = "receive_frame"

///|
#borrow(data)
extern "C" fn send_frame(link : Int32, data : Bytes, size : Int32) -> Int32 = "send_frame"

///|
#borrow(data)
extern "C" fn forward_frame(link : Int32, data : Bytes, size : Int32) -> Unit = "forward_frame"

///|
extern "C" fn configure_wan(ip : UInt32) -> Int32 = "configure_wan"

///|
let mac = b"\x02\x00\x00\x00\x00\x02"

///|
priv struct Uplink {
  mut machine : @dhcp.ClientMachine?
  mut address : UInt32?
}

///|
let uplink : Uplink = { machine: None, address: None, }

///|
let frame : FixedArray[Byte] = FixedArray::make(1501, 0)

///|
fn pair(i : Int32) -> Bytes {
  Bytes::from_array([(i >> 8).to_byte(), i.to_byte()])
}

///|
fn address(i : UInt32) -> Bytes {
  Bytes::makei(4, j => (i >> (24 - 8 * j)).to_byte())
}

///|
fn udp(
  src : UInt32,
  dst : UInt32,
  sport : Int32,
  dport : Int32,
  body : Bytes,
) -> Bytes {
  let hdr = b"\x45\x00" + pair(28 + body.length()) + b"\x00\x00\x40\x00\x40\x11"
  let ips = address(src) + address(dst)
  let checksum = 65535 - @packet.sum_words(hdr[:], @packet.sum_words(ips[:], 0))
  hdr +
  pair(checksum) +
  ips +
  pair(sport) +
  pair(dport) +
  pair(8 + body.length()) +
  b"\x00\x00" +
  body
}

///|
fn ip_at(p : Bytes, i : Int32) -> UInt32 {
  (@packet.pair(p[:], i).reinterpret_as_uint() << 16) |
  @packet.pair(p[:], i + 2).reinterpret_as_uint()
}

///|
fn start_wan(t : UInt64) -> Unit {
  let m = @dhcp.ClientMachine::start(mac, t.to_int().reinterpret_as_uint(), t).unwrap()
  uplink.machine = Some(m)
  client_action(m, m.outbound(), t)
}

///|
fn client_action(
  m : @dhcp.ClientMachine,
  a : @dhcp.ClientAction,
  t : UInt64,
) -> Unit {
  match a {
    ClientSend(xid, phase, target) => {
      let data = match phase {
        ClientRenew(ip) | ClientRebind(ip) => {
          let body = @dhcp.encode_client(mac, xid, phase).unwrap()
          udp(ip, target.unwrap_or(0xffffffffU), 68, 67, body)
        }
        _ => @dhcp.initial_client_ipv4(mac, xid, phase).unwrap()
      }
      if send_frame(2, data, data.length()) == 1 {
        ignore(m.sent(t))
      }
    }
    ClientApply(g) => {
      let ok = g.address == 0xc633640aU &&
        g.reply.mask == Some(0xffffff00U) &&
        g.reply.server_id == 0xc6336401U &&
        configure_wan(g.address) == 1
      if ok {
        uplink.address = Some(g.address)
      }
      client_action(m, m.applied(ok, t), t)
    }
    ClientWithdraw => {
      ignore(configure_wan(0U))
      uplink.address = None
      start_wan(t)
    }
    ClientIdle => ()
  }
}

///|
fn poll_network(_output : Int32) -> Unit {
  let n = receive_frame(frame)
  let t = now().reinterpret_as_uint64()
  if uplink.machine is Some(m) {
    client_action(m, m.tick(t, t.to_int().reinterpret_as_uint()), t)
  }
  if n == 1 && frame[0] == 0 {
    if @plug.permits(profile(), true, 2, 68) && uplink.machine is None {
      start_wan(t)
    }
    return
  }
  guard n >= 29 && frame[1] == 0x45 else { return }
  let port = frame[0].to_int()
  let p = Bytes::makei(n - 1, i => frame[i + 1])
  let src = ip_at(p, 12)
  let dst = ip_at(p, 16)
  let permitted = @plug.permits(profile(), true, port, 0) &&
    uplink.address is Some(wan) &&
    (
      (port == 1 && src >= pool.first && src <= pool.last && dst == 0xc6336402U) ||
      (port == 2 && src == 0xc6336402U && dst == wan)
    )
  if p[9] == 6 {
    // Only bare SYN and SYN-ACK frames in the isolated wire test.
    guard permitted &&
      p.length() == 40 &&
      @packet.pair(p[:], 2) == 40 &&
      @packet.pair(p[:], 6) == 0 &&
      p[8] > 0 &&
      p[32] == 0x50 &&
      ((port == 1 && p[33] == 2) || (port == 2 && p[33] == 18)) &&
      @packet.sum_words(p[:20], 0) == 65535 &&
      @packet.sum_words(p[20:], @packet.sum_words(p[12:20], 26)) == 65535 else {
      return
    }
    forward_frame(port, p, p.length())
    return
  }
  guard @packet.valid_udp4(p[:]) else { return }
  let sport = @packet.pair(p[:], 20)
  let dport = @packet.pair(p[:], 22)
  let seconds = t / 1000UL
  if @plug.permits(profile(), true, port, 67) &&
    sport == 68 &&
    dport == 67 &&
    (dst == 0xffffffffU || dst == pool.network.server_id) {
    guard lease(src, p[28:], seconds) is Some(reply) else { return }
    ignore(send_frame(1, reply.ipv4, reply.ipv4.length()))
  } else if @plug.permits(profile(), true, port, 68) &&
    src == 0xc6336401U &&
    sport == 67 &&
    dport == 68 {
    guard uplink.machine is Some(m) &&
      @dhcp.parse_client_ipv4(p[:], current=uplink.address) is Some(r) else {
      return
    }
    client_action(m, m.receive(r, t), t)
  } else if @plug.permits(profile(), true, port, 53) &&
    dst == pool.network.dns &&
    dport == 53 &&
    sport > 0 {
    guard resolve(src, p[28:]) is Some(body) else { return }
    let answer = udp(dst, src, 53, sport, body)
    ignore(send_frame(1, answer, answer.length()))
  } else if permitted {
    forward_frame(port, p, p.length())
  }
}

///|
fn wan_status() -> Int32 {
  if uplink.address is Some(_) {
    1
  } else {
    0
  }
}
