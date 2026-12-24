///|
priv struct RescueLease {
  value : (String, String?)?
  rejected : Array[String]
  seconds : UInt32?
}

///|
/// Request both options. Recovery never advertises a router. Only the
/// named profile supplies one on-link resolver, on both bind and renewal.
fn rescue_lease(get : (String) -> String?, named~ : Bool) -> RescueLease {
  let rejected : Array[String] = []
  // Replayed ACKs retain their original deadline and advertise only the
  // remaining lifetime. Reject expired, malformed and overlong leases.
  let seconds = match get("lease") {
    Some(value) if !value.is_empty() &&
      value.iter().all(c => c.is_ascii_digit()) =>
      Some(@string.parse_uint(value, radix=10)) catch {
        _ => None
      }
    _ => None
  }
  if !(seconds is Some(1U..<=60U)) {
    rejected.push("lease")
  }
  let resolver = get("dns")
  for
    (field, expected) in [
      ("interface", Some("eth0")),
      ("serverid", Some("10.0.2.15")),
      ("subnet", Some("255.255.255.0")),
      ("router", None),
    ] {
    if get(field) != expected {
      rejected.push(field)
    }
  }
  if resolver != (if named { Some("10.0.2.15") } else { None }) {
    rejected.push("dns")
  }
  let address = get("ip")
  if !(address is Some("10.0.2.32" | "10.0.2.33" | "10.0.2.34" | "10.0.2.35")) {
    rejected.push("ip")
  }
  {
    value: if rejected.is_empty() {
      Some((address.unwrap(), resolver))
    } else {
      None
    },
    rejected,
    seconds,
  }
}

///|
/// Only field names and a parsed duration leave the callback environment.
fn RescueLease::diagnostic(self : RescueLease, action : String) -> String {
  let fields = if self.rejected.is_empty() {
    "none"
  } else {
    self.rejected.join(",")
  }
  let seconds = self.seconds.map(s => s.to_string()).unwrap_or("unavailable")
  "lease-check \{action} rejected=\{fields} lifetime=\{seconds}"
}

///|
fn check_rescue_ack(
  ack : @dhcp.ClientReply,
  named~ : Bool,
  action : String,
) -> RescueLease raise {
  let checked = rescue_lease(
    key => {
      match key {
        "ip" => Some(dhcp_ipv4(ack.address))
        "serverid" => Some(dhcp_ipv4(ack.server_id))
        "lease" => ack.lease_seconds.map(n => n.to_string())
        "interface" => Some("eth0")
        "subnet" => ack.mask.map(dhcp_ipv4)
        "router" => ack.routers.map(v => v.map(dhcp_ipv4).join(" "))
        "dns" => ack.resolvers.map(v => v.map(dhcp_ipv4).join(" "))
        _ => None
      }
    },
    named~,
  )
  println(checked.diagnostic(action))
  guard checked.value is Some(_) else { fail("invalid recovery lease") }
  checked
}

///|
async fn rescue_network() -> Unit {
  guard @fs.read_text("/sys/class/net/eth0/address").trim() ==
    "52:54:00:00:03:02" &&
    !@fs.exists("/sys/class/net/eth1") else {
    fail("expected isolated LAN")
  }
  peer_ip(["addr", "flush", "dev", "eth0"])
  peer_ip(["link", "set", "dev", "eth0", "up"])
  let t = station_socket("eth0")
  defer t.close()
  let mode = @env.get_env_var("OPENLEPUS_RESCUE_CLIENT")
  if mode == Some("static") {
    for _ in 0..<2 {
      guard exchange(t, wan_xid(), ClientDiscover) is None else {
        fail("unexpected recovery offer")
      }
    }
    address("eth0", "10.0.2.20/24")
    println("wr static 10.0.2.20")
    return rescue_console("10.0.2.20", () => fail("no lease"))
  }
  guard mode is Some("dhcp" | "dns" | "dns-auto") else {
    fail("unknown Rescue client mode")
  }
  let named = mode != Some("dhcp")
  let automatic = mode == Some("dns-auto")
  let start = @async.now()
  let ack = @async.with_timeout(2000, () => acquire_lease(t))
  let checked = check_rescue_ack(ack, named~, "bound")
  let (ip, resolver) = checked.value.unwrap()
  let bound = @async.now() - start
  guard bound < 2000L else { fail("slow DHCP discovery") }
  address("eth0", ip + "/24")
  if resolver is Some(server) {
    guard !@fs.exists("/etc/hosts") else { fail("unexpected hosts file") }
    @fs.write_text("/etc/resolv.conf", "nameserver \{server}\n")
  }
  println("wr bound \{ip} \{bound}")
  async fn renew() -> RescueLease {
    guard exchange(
        t,
        wan_xid(),
        ClientRenew(ack.address),
        server=Some(ack.server_id),
        wait=1900,
      )
      is Some(next) else {
      fail("missing renewal")
    }
    let lease = check_rescue_ack(next, named~, "renew")
    guard lease.value == checked.value else { fail("changed recovery lease") }
    lease
  }
  if resolver is Some(_) &&
    @env.get_env_var("OPENLEPUS_DNS_PROBE") == Some("verify") {
    rescue_transport(ip)
  }
  @async.with_task_group(group => {
    if automatic {
      group.spawn_bg(no_wait=true, () => {
        let mut current = checked
        for ;; {
          @async.sleep(current.seconds.unwrap().reinterpret_as_int() * 500)
          current = renew()
          println(
            "wr automatic \{ip} \{resolver.unwrap()} \{@async.now()-start}",
          )
        }
      })
    }
    rescue_console(ip, resolver~, () => {
      guard !automatic else { fail("manual renewal in automatic fixture") }
      let sent = @async.now()
      ignore(renew())
      @async.now() - sent
    })
  })
}

///|
async fn run_rescue_client() -> Unit {
  @async.with_timeout(60000, rescue_network) catch {
    e if @async.is_being_cancelled() => raise e
    e => println("wr failed \{e}")
  }
  for ;; {
    @async.sleep(60000)
  }
}
