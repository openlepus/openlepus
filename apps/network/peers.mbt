///|
async fn upstream() -> Unit {
  if uplink_fixture() {
    return uplink_peer()
  }
  address("eth0", "192.0.2.1/24")
  // Independent reference DNS on the WAN peer. Production devices do not
  // inject lab host records into their own resolver.
  start_dns([
    "--no-resolv", "--no-hosts", "--listen-address=192.0.2.1", "--bind-interfaces",
    "--user=root", "--group=root", "--host-record=origin.example.com,192.0.2.1",
    "--local=/origin.example.com/", "--pid-file=/run/upstream-dns.pid",
  ])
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
/// udhcpc calls this executable with the options received from the server.
async fn bound() -> Unit {
  let ip = @env.get_env_var("ip").unwrap()
  let gw = @env.get_env_var("router").unwrap()
  let dns = @env.get_env_var("dns").unwrap()
  let mask = @env.get_env_var("subnet").unwrap()
  busy(["ifconfig", @env.get_env_var("interface").unwrap(), ip, "netmask", mask])
  busy(["ip", "route", "replace", "default", "via", gw])
  @fs.write_text("/etc/resolv.conf", "nameserver \{dns}\n")
  if @env.get_env_var("interface") != Some("wlan1") {
    @fs.write_text("/run/peer-lease", "\{gw}\n\{ip}\n\{mask}")
  }
  println("lease=\{ip} mask=\{mask} gateway=\{gw} dns=\{dns}")
  if verification() && @env.get_env_var("OPENLEPUS_DNS_PROBE") == Some("verify") {
    let marker = if @env.get_env_var("interface") == Some("wlan1") {
      "wireless"
    } else {
      "wired"
    }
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
  busy(["ip", "link", "set", "eth0", "up"])
  if verification() &&
    @env.get_env_var("OPENLEPUS_LEASE_LIFECYCLE") == Some("verify") {
    // Keep the independent client alive through its own T1, T2 and expiry.
    // The ordinary relay and first-access clients still use one-shot leases.
    // BusyBox clamps leases below 30 seconds. Five-second retries span
    // the remaining 20 seconds after T1 instead of abandoning it early.
    busy([
      "udhcpc", "-i", "eth0", "-s", "/lab", "-f", "-T", "5", "-x", "lease:40",
    ])
    return
  }
  lease("eth0")
  for ;; {
    @async.sleep(1800000)
    lease("eth0")
  }
}

///|
async fn lease_callback(event : String) -> Unit {
  match event {
    "bound" | "renew" => bound()
    "deconfig" => {
      busy(["ip", "addr", "flush", "dev", "eth0"])
      busy(["ip", "route", "flush", "dev", "eth0"])
    }
    _ => return
  }
  let addresses = @process.run(
    "/bin/busybox",
    ["ip", "-4", "-o", "addr", "show", "dev", "eth0"],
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
  let first = @fs.read_text("/sys/class/net/eth0/address").trim()
  let (lan, host) = if first == "52:54:00:00:02:02" {
    ("eth0", "eth1")
  } else {
    ("eth1", "eth0")
  }
  address(host, "10.0.2.15/24")
  busy(["ip", "link", "set", lan, "up"])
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
    let requested = uplink_fixture() && @fs.exists("/run/peer-action")
    if requested {
      @fs.remove("/run/peer-action")
    }
    if requested || uptime() >= renew || lab_ping(gateway) != Reply {
      lease(lan)
      if @fs.read_text("/run/peer-lease") != current {
        return
      }
      // The lease callback precedes the relay handoff. Let the test peer
      // distinguish a retained listener from one still being replaced.
      if uplink_fixture() {
        println("relay retained")
      }
      renew = uptime() + 1800
    }
  }
}

///|
/// The disposable client remains an independent reference implementation.
async fn lab_ping(ip : String) -> @model.Reachability {
  let result = @process.run(
    "/bin/busybox",
    ["ping", "-q", "-c1", "-W1", ip],
    stdout=Collect,
    stderr=Collect,
  )
  if result.exit_code == 0 {
    Reply
  } else if result.exit_code == 1 &&
    result.stdout_text().contains("1 packets transmitted, 0 packets received") {
    NoReply
  } else {
    Unverified
  }
}

///|
async fn lease(lan : String) -> Unit {
  busy([
    "udhcpc", "-i", lan, "-s", "/lab", "-f", "-q", "-T", "1", "-x", "hostname:openlepus-client",
  ])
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
  let url = if verification() &&
    @env.get_env_var("OPENLEPUS_ORIGIN") == Some("verify") {
    "http://origin.example.com/"
  } else if uplink_fixture() {
    "http://transfer.example.com/"
  } else {
    "http://origin.test/"
  }
  for ;; {
    let result = @process.run(
      "/bin/busybox",
      ["wget", "-T", "2", "-qO-", url],
      stdout=Collect,
    )
    if result.exit_code == 0 {
      println("probe \{result.stdout_text().trim()}")
    } else {
      println("probe failed")
    }
    @async.sleep(1000)
  }
}
