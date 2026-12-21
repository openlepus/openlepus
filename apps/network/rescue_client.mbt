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
/// Only this instance's udhcpc subprocess receives these notifications.
/// The callback never changes an interface, route or resolver.
fn rescue_callback(action : String) -> Unit {
  match action {
    "bound" | "renew" => {
      let named = @env.get_env_var("OPENLEPUS_RESCUE_CLIENT")
        is Some("dns" | "dns-auto")
      let checked = rescue_lease(@env.get_env_var, named~)
      println(checked.diagnostic(action))
      let lease = match checked.value {
        Some((ip, Some(server))) => "\{ip} \{server}"
        Some((ip, None)) => ip
        None => "invalid"
      }
      println("lease-event \{action} \{lease}")
    }
    "deconfig" | "nak" => println("lease-event \{action}")
    _ => ()
  }
}

///|
async fn rescue_network() -> Unit {
  guard @fs.read_text("/sys/class/net/eth0/address").trim() ==
    "52:54:00:00:03:02" &&
    !@fs.exists("/sys/class/net/eth1") else {
    fail("expected isolated LAN")
  }
  busy(["ip", "addr", "flush", "dev", "eth0"])
  busy(["ip", "link", "set", "eth0", "up"])
  let args = [
    "udhcpc", "-i", "eth0", "-s", "/lab", "-n", "-f", "-t", "2", "-T", "1", "-o",
    "-O", "1", "-O", "3", "-O", "6", "-O", "51", "-O", "54",
  ]
  match @env.get_env_var("OPENLEPUS_RESCUE_CLIENT") {
    Some("static") => {
      // A finite negative control. Never use the static address to hide a
      // failed timed lease or a bad ACK in the DHCP case.
      args.push("-q")
      let result = @async.with_timeout(5000, () => {
        @process.run(
          "/bin/busybox",
          args,
          stdout=Collect,
          stderr=DuplicateStdout,
        )
      })
      let log = result.stdout_text()
      guard result.exit_code == 1 &&
        log.contains("broadcasting discover") &&
        log.contains("no lease") &&
        !log.contains("lease-event bound") else {
        fail("expected an unanswered DHCP discovery")
      }
      address("eth0", "10.0.2.20/24")
      println("wr static 10.0.2.20")
      rescue_console("10.0.2.20", () => fail("no lease"))
    }
    Some("dhcp" | "dns" | "dns-auto") => rescue_dhcp(args)
    _ => fail("unknown Rescue client mode")
  }
}

///|
/// Keep the same foreground client alive across HTTP sessions. An unsolicited
/// event, a second discovery or an ACK for another address cannot satisfy a
/// pending manual renewal.
async fn rescue_dhcp(args : Array[String]) -> Unit {
  @async.with_task_group(group => {
    let start = @async.now()
    let child = @process.spawn(
      group,
      "/bin/busybox",
      args,
      stdout=Collect,
      stderr=DuplicateStdout,
      cancel_handler=@process.hard_cancel(),
    )
    defer child.stdout.close()
    guard @linux.Process::open(child.pid) is Some(client) else {
      fail("DHCP client exited")
    }
    defer client.close()
    let ready = @async.Semaphore(1, initial_value=0)
    let mut lease = ""
    let mut pending = false
    let automatic = @env.get_env_var("OPENLEPUS_RESCUE_CLIENT") ==
      Some("dns-auto")
    group.spawn_bg(() => {
      while child.stdout.text.read_line() is Some(line) {
        if line.has_prefix("lease-check ") {
          println(line)
          continue
        }
        guard line.strip_prefix("lease-event ") is Some(event) else { continue }
        if event == "deconfig" && lease == "" {
          continue
        }
        if lease == "" &&
          event.strip_prefix("bound ") is Some(value) &&
          value != "invalid" {
          lease = value.to_owned()
        } else if pending && event == "renew \{lease}" {
          pending = false
        } else if automatic && event == "renew \{lease}" {
          println("wr automatic \{lease} \{@async.now() - start}")
          continue
        } else {
          fail("unexpected DHCP callback \{event}")
        }
        ready.release()
      }
      fail("DHCP client stopped")
    })
    @async.with_timeout(2000, () => ready.acquire())
    let bound = @async.now() - start
    guard bound < 2000L else { fail("slow DHCP discovery") }
    let (ip, resolver) = match lease.split_once(" ") {
      Some((ip, server)) => (ip.to_owned(), Some(server.to_owned()))
      None => (lease, None)
    }
    let named = @env.get_env_var("OPENLEPUS_RESCUE_CLIENT")
      is Some("dns" | "dns-auto")
    guard named == (resolver is Some(_)) else { fail("unexpected DNS lease") }
    address("eth0", ip + "/24")
    if resolver is Some(server) {
      guard !@fs.exists("/etc/hosts") else { fail("unexpected hosts file") }
      @fs.write_text("/etc/resolv.conf", "nameserver \{server}\n")
    }
    println("wr bound \{ip} \{bound}")
    if resolver is Some(_) &&
      @env.get_env_var("OPENLEPUS_DNS_PROBE") == Some("verify") {
      rescue_transport(ip)
    }
    rescue_console(ip, resolver~, () => {
      guard !automatic else { fail("manual renewal in automatic fixture") }
      let sent = @async.now()
      pending = true
      guard client.send(User1) else { fail("lost DHCP client") }
      @async.with_timeout(2000, () => ready.acquire())
      @async.now() - sent
    })
  })
}

///|
async fn run_rescue_client() -> Unit {
  try {
    busy(["stty", "-F", "/dev/console", "-echo"])
    @async.with_timeout(60000, rescue_network)
  } catch {
    err if @async.is_being_cancelled() => raise err
    err => println("wr failed \{err}")
  }
  // PID 1 must never retry a failed observation.
  for ;; {
    @async.sleep(60000)
  }
}
