///|
async fn upstream() -> Unit {
  if uplink_fixture() {
    return uplink_peer()
  }
  address("eth0", "192.0.2.1/24")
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
    @fs.write_text("/run/gateway", gw)
  }
  println("lease=\{ip} mask=\{mask} gateway=\{gw} dns=\{dns}")
}

///|
/// A single isolated LAN peer. No host link, relay or upstream probe.
async fn lease_client() -> Unit {
  busy(["ip", "link", "set", "eth0", "up"])
  lease("eth0")
  for ;; {
    @async.sleep(1800000)
    lease("eth0")
  }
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
    group.spawn_bg(() => relay())
    group.spawn_bg(() => {
      let mut renew = uptime() + 1800
      for ;; {
        @async.sleep(1500)
        let requested = uplink_fixture() && @fs.exists("/run/peer-action")
        if requested {
          @fs.remove("/run/peer-action")
        }
        if requested ||
          uptime() >= renew ||
          ping(@fs.read_text("/run/gateway")) != Reply {
          lease(lan)
          renew = uptime() + 1800
        }
      }
    })
    probes()
  })
}

///|
async fn lease(lan : String) -> Unit {
  busy([
    "udhcpc", "-i", lan, "-s", "/lab", "-f", "-q", "-T", "1", "-x", "hostname:openlepus-client",
  ])
}

///|
/// Pass TLS bytes from the restricted host link to the leased gateway.
async fn relay() -> Unit {
  let listener = @socket.TcpServer(
    @socket.Addr(@socket.IpAddr("10.0.2.15"), 443),
    reuse_addr=true,
  )
  defer listener.close()
  println("relay ready")
  listener.run_forever(allow_failure=true, max_connections=32) <| browser => {
    defer browser.close()
    let remote = @socket.Tcp::connect(
      @socket.Addr(@socket.IpAddr(@fs.read_text("/run/gateway")), 443),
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
  let url = if uplink_fixture() {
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
