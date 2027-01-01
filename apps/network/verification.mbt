///|
/// Only lab_board supplies this adapter. Its commands are absent from the
/// direct device and gated off on installed systems.
priv enum Checkpoint {
  Observe(Listeners)
  Activation
  Rollback
}

///|
fn verification() -> Bool {
  @env.get_env_var("OPENLEPUS_STATION") == Some("verify") &&
  @env.get_env_var("OPENLEPUS_SLOT") is None
}

///|
async fn check_radio_fault() -> Unit {
  if verification() &&
    @fs.exists("/run/radio-fault") &&
    @fs.read_text("/run/radio-fault") == "hold-radio" {
    fail("verification radio interrupted")
  }
}

///|
async fn count_instances(service : Daemon, pids : Array[String]) -> Int32 {
  let mut count = 0
  for pid in pids {
    if (service.matches(pid) catch {
        err if @async.is_being_cancelled() => raise err
        _ => false
      }) {
      count += 1
    }
  }
  count
}

///|
async fn report_instances() -> Unit {
  let pids = @fs.readdir("/proc").filter(entry => {
    pid_number(entry[:]) is Some(_)
  })
  let wired = count_instances(daemon(Lan, Dns, service_layout()), pids)
  let radio = count_instances(daemon(Radio, Dns, service_layout()), pids)
  let proxy = count_instances(Httpd, pids)
  let ap = count_instances(access_point, pids)
  let station = count_instances(station_client, pids)
  println(
    "owner: lan-dns=\{wired} radio-dns=\{radio} proxy=\{proxy} ap=\{ap} station=\{station}",
  )
  let lan_dhcp = count_instances(daemon(Lan, Dhcp, service_layout()), pids)
  let radio_dhcp = count_instances(daemon(Radio, Dhcp, service_layout()), pids)
  println("owner: lan-dhcp=\{lan_dhcp} radio-dhcp=\{radio_dhcp}")
}

///|
async fn verification_pid(service : Daemon) -> String {
  service.pid().unwrap_or(0).to_string() catch {
    err if @async.is_being_cancelled() => raise err
    _ => "0"
  }
}

///|
/// Linux labels proportional set size in KiB as kB. Keep an unreadable
/// sample distinct from a shared provider and from a measured value.
async fn verification_pss(service : Daemon, pid : String) -> String {
  guard pid != "0" else { return "unknown" }
  let rollup = @fs.read_text("/proc/" + pid + "/smaps_rollup") catch {
    err if @async.is_being_cancelled() => raise err
    _ => return "unknown"
  }
  guard verification_pid(service) == pid else { return "unknown" }
  for line in rollup.split("\n") {
    lexmatch line {
      re"^Pss:[ \t]+" + (re"[0-9]+" as kib) + re"[ \t]+kB$" =>
        return kib.to_owned()
      _ => ()
    }
  }
  "unknown"
}

///|
async fn dns_action(action : String) -> Unit {
  let lan_dns = daemon(Lan, Dns, service_layout())
  let radio_dns = daemon(Radio, Dns, service_layout())
  let file = lan_dns.pidfile()
  let hidden = file + ".hidden"
  match action {
    "dhcp-status" => {
      let provider = daemon(Lan, Dhcp, service_layout())
      let wired = verification_pid(provider)
      let radio = verification_pid(daemon(Radio, Dhcp, service_layout()))
      let dns = verification_pid(lan_dns)
      let dns_kib = verification_pss(lan_dns, dns)
      let dhcp_kib = if wired == dns && wired != "0" {
        "shared"
      } else {
        verification_pss(provider, wired)
      }
      println("owner: pids lan-dhcp=\{wired} radio-dhcp=\{radio}")
      println(
        "owner: lan-pss-kib dns=\{dns_kib} dhcp=\{dhcp_kib} at=\{uptime()}",
      )
      return
    }
    "dns-status" => {
      let wired = verification_pid(lan_dns)
      let radio = verification_pid(radio_dns)
      let proxy = verification_pid(Httpd)
      let ap = verification_pid(access_point)
      let station = verification_pid(station_client)
      println(
        "owner: pids lan-dns=\{wired} radio-dns=\{radio} proxy=\{proxy} ap=\{ap} station=\{station}",
      )
      return
    }
    "pause-lan-dns" | "resume-lan-dns" => {
      let sig : @linux.Signal = if action == "pause-lan-dns" {
        Pause
      } else {
        Resume
      }
      guard lan_dns.signal(sig) is Some(_) else { fail("no LAN DNS") }
    }
    "hide-lan-pid" => @fs.rename(file, hidden)
    "restore-lan-pid" => @fs.rename(hidden, file)
    "stop-lan-dns" => lan_dns.stop()
    "stop-radio-dns" => radio_dns.stop()
    "stop-lan-dhcp" => daemon(Lan, Dhcp, service_layout()).stop()
    "stop-radio-dhcp" => daemon(Radio, Dhcp, service_layout()).stop()
    _ => return
  }
  println("owner: \{action}")
}

///|
/// Inspect Linux independently of the owner's published lease.
fn previous_client(cmdline : String) -> Bool {
  cmdline.split("\u0000").to_array() is [_, _, "-f", "-p", pidfile, ..] &&
  pidfile.to_owned() == "/run/wan.pid"
}

///|
async fn report_wan(services : Listeners) -> Unit {
  let wan = discover_ports().wan
  for kind in ["addr", "route"] {
    let result = @process.run(
      "/sbin/ip",
      ["-4", kind, "show", "dev", wan],
      stdout=Collect,
      accepted_exit_code=c => c == 0,
    )
    for line in result.stdout_text().split("\n") {
      let value = line.trim()
      if value.has_prefix("inet ") || value.has_prefix("default ") {
        println("owner: wan \{value}")
      }
    }
  }
  if services.worker(Dns) is Dnsd(_) {
    if services.channel is Some(channel) &&
      channel.installed is Some(pair) &&
      services.current(channel) &&
      !services.writing &&
      channel.owner is Child(process) &&
      process.try_wait() is None {
      for address in [pair.primary, pair.alternate] {
        if address is Some(ip) {
          println("owner: wan server=\{ip}@\{wan}")
        }
      }
    }
  } else if @fs.exists(WAN_SERVERS) {
    for line in @fs.read_text(WAN_SERVERS).split("\n") {
      if !line.is_empty() {
        println("owner: wan \{line}")
      }
    }
  }
  let mut clients = 0
  for entry in @fs.readdir("/proc") {
    guard pid_number(entry[:]) is Some(_) else { continue }
    let line = @fs.read_text("/proc/" + entry + "/cmdline") catch {
      err if @async.is_being_cancelled() => raise err
      _ => continue
    }
    if previous_client(line) {
      clients += 1
    }
  }
  println("owner: wan clients=\{clients}")
}

///|
async fn lab_control(point : Checkpoint) -> Unit {
  let path = "/run/owner-action"
  guard @fs.exists(path) else { return }
  let action = @fs.read_text(path) catch {
    err if @async.is_being_cancelled() => raise err
    _ => return
  }
  let name = match (action, point) {
    ("wan-status", Observe(services)) => {
      @fs.remove(path, allow_missing=true)
      report_wan(services)
      return
    }
    ("wan-drop-default" | "wan-resolver-generation", Observe(services)) => {
      @fs.remove(path, allow_missing=true)
      guard services.channel is Some(channel) &&
        services.current(channel) &&
        channel.installed is Some(_) else {
        fail("no installed resolver")
      }
      if action == "wan-drop-default" {
        // Only the first gateway of the isolated DHCP peer is eligible.
        let wan = discover_ports().wan
        let index = @string.parse_int(
          @fs.read_text("/sys/class/net/" + wan + "/ifindex").trim().to_owned(),
        )
        guard @netlink.mutate(
            DeleteDefaultRoute(index, b"\xc0\x00\x02\x01"),
            47U,
          )
          is Applied else {
          fail("fixture route removal failed")
        }
      }
      println("owner: resolver generation=\{channel.generation}")
      return
    }
    ("wan-carrier", Observe(_)) => {
      @fs.remove(path, allow_missing=true)
      let wan = discover_ports().wan
      let value = @fs.read_text("/sys/class/net/" + wan + "/carrier")
        .trim()
        .to_owned()
      println("owner: wan carrier=\{value}")
      return
    }
    ("owner-status", Observe(_)) => {
      @fs.remove(path, allow_missing=true)
      report_instances()
      return
    }
    ("hold-activation", Activation) => "activation"
    ("hold-rollback", Rollback) => "rollback"
    ("hold-activation" | "hold-rollback", Observe(_)) => return
    (_, Observe(_)) => {
      @fs.remove(path, allow_missing=true)
      dns_action(action) catch {
        err if @async.is_being_cancelled() => raise err
        _ => println("owner: DNS action failed")
      }
      return
    }
    _ => return
  }
  @fs.remove(path, allow_missing=true)
  println("owner: \{name} held")
  for ;; {
    @async.sleep(10000)
  }
}
