///|
async fn upstream() -> Unit {
  if uplink_fixture() {
    return uplink_peer()
  }
  address("eth0", "192.0.2.1/24")
  // Only the isolated WAN peer knows the origin. Keep its TCP and UDP
  // listeners alive for exactly the lifetime of the HTTP endpoint.
  let record = @dns.Record::new("origin.example.com", A(0xc0000201U)).unwrap()
  @dnsd.serve(
    @socket.Addr(@socket.IpAddr("192.0.2.1"), 53),
    [record],
    None,
    _ => serve_origin(),
    local_only=true,
  )
}

///|
async fn serve_origin() -> Unit {
  let server = @http.Server(
    @socket.Addr(@socket.IpAddr("192.0.2.1"), 80),
    reuse_addr=true,
  )
  defer server.close()
  // This peer must serve the controlled origin without a management route.
  let opened = @async.with_timeout_opt(1500, () => {
    let conn = @socket.Tcp::connect(
      @socket.Addr(@socket.IpAddr("192.0.2.2"), 443),
    )
    conn.close()
    true
  }) catch {
    _ => Some(false)
  }
  guard opened != Some(true) else { fail("unexpected WAN management access") }
  println("upstream ready, WAN management denied")
  server.run_forever(allow_failure=true) <| ((_, conn) => {
    conn.send_response(200, "OK")
    conn.text.write("source=\{conn.remote_addr().ip}\n")
  })
}

///|
/// Exercise the leased endpoint from the client's own network namespace.
/// Use the independent readiness decoder for both providers.
async fn peer_dns_tcp(
  ip : String,
  target : @socket.Addr,
  marker : String,
) -> Bool {
  @async.with_timeout(2000, () => {
    let stream = @socket.Tcp::connect(target)
    defer stream.close()
    guard stream.local_addr().ip == @socket.IpAddr(ip[:]) else { return false }
    let query = dns_request(@async.now().to_uint16())
    stream.write(Bytes::from_array([0, query.length().to_byte()]) + query)
    let prefix = stream.read_exactly(2)
    let size = (prefix[0].to_int() << 8) | prefix[1].to_int()
    size is (12..<=512) && dns_answer(stream.read_exactly(size), query, marker)
  })
}

///|
async fn bound(
  dev : String,
  ack : @dhcp.ClientReply,
  previous? : String,
) -> Unit {
  guard ack.mask is Some(mask32) &&
    ack.routers is Some([gateway, ..]) &&
    ack.resolvers is Some([server, ..]) else {
    fail("incomplete LAN lease")
  }
  let ip = dhcp_ipv4(ack.address)
  let mask = dhcp_ipv4(mask32)
  let gw = dhcp_ipv4(gateway)
  let dns = dhcp_ipv4(server)
  guard @model.IPv4Interface::from_mask(ip, mask) is Some(net) else {
    fail("invalid LAN mask")
  }
  let assignment = "\{gw}\n\{ip}\n\{mask}"
  // An unchanged lease keeps active browser and subscription sockets usable.
  if previous != Some(assignment) {
    peer_ip(["addr", "flush", "dev", dev])
    address(dev, ip + "/" + net.prefix.to_string())
    peer_ip(["route", "replace", "default", "via", gw, "dev", dev])
  }
  @fs.write_text("/etc/resolv.conf", "nameserver \{dns}\n")
  if dev != "wlan1" {
    @fs.write_text("/run/peer-lease", assignment)
  }
  println("lease=\{ip} mask=\{mask} gateway=\{gw} dns=\{dns}")
  if verification() && @env.get_env_var("OPENLEPUS_DNS_PROBE") == Some("verify") {
    let marker = if dev == "wlan1" { "wireless" } else { "wired" }
    let ok = gw == dns &&
      (peer_dns_tcp(ip, @socket.Addr(@socket.IpAddr(dns[:]), 53), marker) catch {
        err if @async.is_being_cancelled() => raise err
        _ => false
      })
    if ok {
      println("dns tcp \{marker} ready")
    } else {
      println("dns tcp \{marker} failed")
    }
  }
}

///|
/// A single isolated LAN peer. No host link, relay or upstream probe.
async fn lease_client() -> Unit {
  peer_ip(["link", "set", "eth0", "up"])
  if verification() &&
    @env.get_env_var("OPENLEPUS_LEASE_LIFECYCLE") == Some("verify") {
    lifecycle()
    return
  }
  lease("eth0")
  for ;; {
    @async.sleep(1800000)
    lease("eth0")
  }
}

///|
async fn lifecycle_event(event : String) -> Unit {
  let addresses = @process.run(
    "/sbin/ip",
    ["-4", "-o", "addr", "show", "dev", "eth0"],
    stdout=Collect,
    stderr=Collect,
    accepted_exit_code=c => c == 0,
  )
  println(
    "lifecycle \{event} addressed=\{!addresses.stdout_text().trim().is_empty()}" +
    " at_ms=\{@linux.BootTime.milliseconds()}",
  )
}

///|
async fn client() -> Unit {
  // The relay runs in its own guest, outside the router’s ping group policy.
  @fs.write_text("/proc/sys/net/ipv4/ping_group_range", "0 0\n")
  let first = @fs.read_text("/sys/class/net/eth0/address").trim()
  let (lan, host) = if first == "52:54:00:00:02:02" {
    ("eth0", "eth1")
  } else {
    ("eth1", "eth0")
  }
  address(host, "10.0.2.15/24")
  peer_ip(["link", "set", lan, "up"])
  lease(lan)
  @async.with_task_group(group => {
    group.spawn_bg(() => probes())
    for ;; {
      let current = @fs.read_text("/run/peer-lease")
      guard current.split_once("\n") is Some((gw, _)) else {
        fail("missing peer lease")
      }
      let gateway = gw.to_owned()
      // A browser connection on the fixed host link can outlive its LAN
      // source address. Cancel and join every old relay before accepting
      // connections on the new lease. An unchanged renewal keeps them.
      @async.any([
        () => relay(gateway),
        () => wait_for_peer_change(lan, gateway, current),
      ])
    }
  })
}

///|
async fn wait_for_peer_change(
  lan : String,
  gateway : String,
  current : String,
) -> Unit {
  let mut renew = uptime() + 1800
  for ;; {
    @async.sleep(1500)
    let requested = verification() && @fs.exists("/run/peer-action")
    if requested {
      @fs.remove("/run/peer-action")
    }
    if requested || uptime() >= renew || ping(gateway) != Reply {
      lease(lan, previous=current)
      if @fs.read_text("/run/peer-lease") != current {
        return
      }
      // Lease installation precedes the relay handoff. Let the test peer
      // distinguish a retained listener from one still being replaced.
      if verification() {
        println("relay retained")
      }
      renew = uptime() + 1800
    }
  }
}

///|
async fn lease(lan : String, previous? : String) -> Unit {
  let t = station_socket(lan)
  defer t.close()
  let host = if lan == "wlan1" {
    b"openlepus-station"
  } else {
    b"openlepus-client"
  }
  println("lease discovery")
  let ack = acquire_lease(t, hostname=host)
  bound(lan, ack, previous?)
}

///|
async fn peer_get(host : String, timeout : Int32) -> String {
  @async.with_timeout(timeout, () => {
    let target = @socket.Addr::resolve(host[:], port=80, protocol=OnlyV4)
    let (reply, body) = @http.get("http://\{target.ip}/") catch {
      @os_error.OsError(_, raw_code=111, ..) as err => {
        println("probe refused destination=\{target.ip}")
        raise err
      }
      err => raise err
    }
    guard reply.code == 200 else {
      fail("origin HTTP status " + reply.code.to_string())
    }
    @utf8.decode(body.binary())
  })
}

///|
/// Pass TLS bytes from the restricted host link to the leased gateway.
async fn relay(gateway : String) -> Unit {
  let listener = @socket.TcpServer(
    @socket.Addr(@socket.IpAddr("10.0.2.15"), 443),
    reuse_addr=true,
  )
  defer listener.close()
  println("relay ready")
  listener.run_forever(allow_failure=true, max_connections=32) <| browser => {
    defer browser.close()
    let remote = @socket.Tcp::connect(
      @socket.Addr(@socket.IpAddr(gateway), 443),
    )
    defer remote.close()
    @async.any([
      () => browser.write_reader(remote),
      () => remote.write_reader(browser),
    ])
  }
}

///|
async fn probes() -> Unit {
  let host = if verification() &&
    @env.get_env_var("OPENLEPUS_ORIGIN") == Some("verify") {
    "origin.example.com"
  } else if uplink_fixture() {
    "transfer.example.com"
  } else {
    "origin.test"
  }
  for ;; {
    let result = peer_get(host, 2000) catch {
      e if @async.is_being_cancelled() => raise e
      _ => {
        @async.sleep(1000)
        println("probe failed")
        continue
      }
    }
    println("probe \{result.trim()}")
    @async.sleep(1000)
  }
}
