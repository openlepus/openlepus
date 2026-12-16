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
      // Retire the old pool and lease file under the same server identifier.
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
    let servers = if dual { primary + "," + backup } else { primary }
    for ip in [serving, origin] {
      busy(["ip", "addr", "add", "\{ip}/32", "dev", "eth0"])
    }
    let args = [
      "-C",
      "/dev/null",
      "--no-hosts",
      "--no-resolv",
      "--user=nobody",
      "--group=nobody",
      "--dhcp-authoritative",
      // The client requests A and AAAA. Return NODATA for the latter.
      "--local=/example.com/",
      "--local-ttl=300",
      "--no-ping",
      "--dhcp-range=\{offer},\{offer},\{mask},2m",
      "--dhcp-option=3,\{gateway}",
      "--dhcp-option=6,\{servers}",
      "--host-record=transfer.example.com,\{origin}",
      "--dhcp-leasefile=/run/\{offer}.leases",
      "--pid-file=" + Daemon::LanDns.pidfile(),
      "--log-facility=-",
    ]
    if dual {
      args.push("--listen-address=\{gateway},\{backup}")
      args.push("--bind-interfaces")
    } else {
      args.push("--interface=eth0")
    }
    start_dns(args)
    @async.with_task_group(group => {
      ignore(serve_uplink(group, @socket.Addr(@socket.IpAddr(origin), 80)))
      println("uplink ready \{gateway}")
      action = peer_action()
    })
    Daemon::LanDns.stop()
    busy(["ip", "addr", "flush", "dev", "eth0"])
  }
}
