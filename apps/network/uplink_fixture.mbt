///|
fn uplink_fixture() -> Bool {
  @env.get_env_var("OPENLEPUS_UPLINK") == Some("verify") &&
  @env.get_env_var("OPENLEPUS_STATION") == Some("verify") &&
  @env.get_env_var("OPENLEPUS_SLOT") is None
}

///|
async fn peer_action() -> String {
  let path = "/run/peer-action"
  while !@fs.exists(path) {
    @async.sleep(200)
  }
  let action = @fs.read_text(path)
  @fs.remove(path)
  action
}

///|
/// A WAN transition cancels the HTTP handlers and the pending accept.
/// Keep the listener open until both have joined the group.
async fn serve_uplink(
  group : @async.TaskGroup,
  target : @socket.Addr,
) -> @socket.Addr {
  let server = @http.Server(target, reuse_addr=true)
  group.add_defer(() => server.close())
  group.spawn_bg(
    () => {
      server.run_forever(allow_failure=true) <| ((_, conn) => {
        conn.send_response(200, "OK")
        conn.text.write(
          "source=\{conn.remote_addr().ip} destination=\{target.ip}\n",
        )
      })
    },
    no_wait=true,
  )
  server.local_addr()
}

///|
/// Both the nameserver and the HTTP endpoint require the default route.
/// Only the upstream peer knows the A record. A cached answer from the
/// previous subnet cannot reach the new listener.
async fn uplink_peer() -> Unit {
  let dual = @env.get_env_var("OPENLEPUS_WAN_ALTERNATE") == Some("verify")
  let mut action = "uplink-first"
  for ;; {
    if action == "uplink-off" {
      println("uplink offline")
      action = peer_action()
      continue
    }
    let (gateway, prefix, mask, offer, primary, backup, origin) = if action
      is ("uplink-first" | "uplink-reject") {
      // Replace the single offered address under the same server identifier.
      // The original client can then accept the NAK on its next renewal.
      let offer = if action == "uplink-reject" {
        "192.0.2.50"
      } else {
        "192.0.2.40"
      }
      (
        "192.0.2.1", "24", "255.255.255.0", offer, "203.0.113.53", "203.0.113.55",
        "203.0.113.80",
      )
    } else {
      (
        "198.51.100.1", "25", "255.255.255.128", "198.51.100.60", "203.0.113.54",
        "203.0.113.56", "203.0.113.81",
      )
    }
    address("eth0", "\{gateway}/\{prefix}")
    // The isolated WAN has no other path to the unassigned primary.
    // Static mode still resolves through its original gateway.
    let serving = if dual { backup } else { primary }
    let clock = if action == "uplink-next" {
      "203.0.113.124"
    } else {
      "203.0.113.123"
    }
    for ip in [serving, origin, clock] {
      peer_ip(["addr", "add", "\{ip}/32", "dev", "eth0"])
    }
    let record = @dns.Record::new(
      "transfer.example.com",
      A(uplink_ip(origin)),
      ttl=300U,
    ).unwrap()
    // The static client queries the gateway. DHCP clients must reach the
    // advertised resolver across the default route, including failover.
    async fn nameserver(ip : String, run : async () -> Unit) -> Unit {
      @dnsd.serve(
        @socket.Addr(@socket.IpAddr(ip), 53),
        [record],
        None,
        _ => run(),
        local_only=true,
      )
    }
    async fn online() -> Unit {
      @async.with_task_group(group => {
        let time = @socket.UdpServer(@socket.Addr(@socket.IpAddr(clock), 123))
        group.add_defer(() => time.close())
        group.spawn_bg(no_wait=true, () => answer_clock(time, clock, offer))
        ignore(serve_uplink(group, @socket.Addr(@socket.IpAddr(origin), 80)))
        let server = uplink_ip(gateway)
        let network : @dhcp.Network = {
          server_id: server,
          router: server,
          mask: uplink_ip(mask),
          dns: uplink_ip(primary),
        }
        let alternate = if dual { Some(uplink_ip(backup)) } else { None }
        let ip = uplink_ip(offer)
        let ntp = uplink_ip(clock)
        serve_grant(group, network, ip, alternate, ntp)
        println("uplink ready \{gateway}")
        action = peer_action()
      })
    }
    nameserver(gateway, () => nameserver(serving, online))
    peer_ip(["addr", "flush", "dev", "eth0"])
  }
}

///|
/// An independent WAN endpoint. Require the current lease as the packet
/// source and echo the request timestamp. No guest sets the system clock.
async fn answer_clock(
  server : @socket.UdpServer,
  clock : String,
  offer : String,
) -> Unit {
  for ;; {
    let (packet, peer) = server.recv(max_len=68)
    guard peer.ip == @socket.IpAddr(offer) &&
      @ntp.parse(packet) is Some(asked) &&
      @ntp.Timestamp::from_unix_nanoseconds(@linux.Realtime.nanoseconds())
      is Some(now) else {
      continue
    }
    let boot = @linux.BootTime.milliseconds()
    let quality : @ntp.Quality = {
      ..@ntp.Quality::unsynchronized(),
      leap: NoWarning,
      stratum: 2,
      reference: now,
      synchronized: true,
      root_dispersion: 0U,
      error_ns: 0L,
      updated_at_boot_ms: boot,
    }
    if @ntp.answer(asked, quality, now, now, boot, serving=true) is Reply(reply) {
      server.send(reply.encode(), peer)
      println("uplink clock \{clock} source=\{offer}")
    }
  }
}

///|
fn uplink_ip(text : String) -> UInt32 raise {
  guard @socket.IpAddr(text) is Ipv4(ip) else { fail("expected WAN IPv4") }
  ip
}

///|
/// One isolated client and one offered address. Only the current server
/// may reject a renewal. A subnet change waits for rebinding or expiry.
fn uplink_reply(
  request : @dhcp.Request,
  server : UInt32,
  ip : UInt32,
) -> @dhcp.Reply? {
  let kind : @dhcp.ReplyType = match request.kind {
    Discover => Offer
    Request => {
      if request.server_id is Some(other) && other != server {
        return None
      }
      if request.requested.unwrap_or(request.ciaddr) != ip {
        return Some({ kind: Nak, yiaddr: 0U, lease_seconds: None, })
      }
      Ack
    }
    _ => return None
  }
  Some({ kind, yiaddr: ip, lease_seconds: Some(120U), })
}

///|
async fn serve_grant(
  group : @async.TaskGroup,
  network : @dhcp.Network,
  ip : UInt32,
  alternate : UInt32?,
  ntp : UInt32,
) -> Unit {
  let socket = @socket.UdpServer(@socket.Addr::parse("0.0.0.0:67"))
  group.add_defer(() => socket.close())
  // This peer has no default route. Select eth0 for limited broadcasts
  // before enabling SO_BROADCAST for offers and negative acknowledgements.
  guard socket_option(socket.fd(), 1, 25, b"eth0\x00", 5U) == 0 else {
    fail("WAN peer cannot bind eth0")
  }
  guard socket_option(socket.fd(), 1, 6, b"\x01\x00\x00\x00", 4U) == 0 else {
    fail("WAN peer cannot broadcast")
  }
  group.spawn_bg(no_wait=true, () => {
    for ;; {
      let (packet, source) = socket.recv(max_len=1501)
      guard source.port == 68 &&
        packet.length() <= 1500 &&
        @dhcp.parse(packet[:]) is Some(request) &&
        uplink_reply(request, network.server_id, ip) is Some(reply) else {
        continue
      }
      let out = @dhcp.encode(network, request, reply, alternate?, ntp~)
      socket.send(
        out.payload[:],
        @socket.Addr(@socket.IpAddr::v4(out.address), 68),
      )
      if reply.kind is Nak {
        let rejected = dhcp_ipv4(request.requested.unwrap_or(request.ciaddr))
        println(
          "uplink NAK address=\{rejected} server=\{dhcp_ipv4(network.server_id)}",
        )
      }
    }
  })
}
