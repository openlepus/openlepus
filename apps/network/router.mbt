///|
async fn router() -> Unit {
  let ap = @fs.realpath("/sys/class/net/wlan0/phy80211")
  let station = @fs.realpath("/sys/class/net/wlan1/phy80211")
  guard ap != station else { fail("expected two simulated radios") }
  println("simulated radios ready")
  // VirtIO enumeration changes when a dedicated firmware adapter is present.
  // Leave that interface unconfigured in Linux.
  let ports : Map[String, String] = Map([])
  for name in @fs.readdir("/sys/class/net") {
    if name.has_prefix("eth") {
      let mac = @fs.read_text("/sys/class/net/" + name + "/address")
        .trim()
        .to_owned()
      guard !ports.contains(mac) else { fail("ambiguous Ethernet address") }
      ports[mac] = name
    }
  }
  guard ports.get("52:54:00:00:01:01") is Some(wan) &&
    ports.get("52:54:00:00:02:01") is Some(lan) else {
    fail("missing lab Ethernet port")
  }
  let state = if @env.get_env_var("OPENLEPUS_SLOT") is Some(_) {
    "/dev/vda2"
  } else {
    "/dev/vda"
  }
  busy(["mount", "-t", "ext4", state, "/state"])
  // Only the direct boot profile owns vda1. Never format or repair it here.
  if @env.get_env_var("OPENLEPUS_BOOT") == Some("uboot") {
    @fs.mkdir("/data", permission=0o700, allow_existing=true)
    let status = @process.run(
      "/bin/busybox",
      [
        "mount", "-t", "ext4", "-o", "nodev,nosuid,noexec,noatime", "/dev/vda1",
        "/data",
      ],
      accepted_exit_code=_ => true,
    )
    if status.exit_code == 0 {
      println("persistent data mounted")
    } else {
      println("persistent data unavailable")
    }
  }
  // Complete interrupted resets before either controller reads a setting.
  if @env.get_env_var("OPENLEPUS_SLOT") is Some(_) && @fs.exists("/state/reset") {
    for file in ["settings", "settings.tmp", "wireless", "wireless.tmp"] {
      let path = "/state/" + file
      if @fs.exists(path) {
        @fs.remove(path)
      }
    }
    busy(["sync"])
    @fs.remove("/state/reset")
    busy(["sync"])
    println("factory reset complete")
  }
  let saved = "/state/settings"
  let mut good = if @env.get_env_var("OPENLEPUS_SLOT") != Some("R") &&
    @fs.exists(saved) {
    @model.Settings::decode(@fs.read_text(saved))
  } else {
    @model.Settings::initial()
  }
  guard good.problem() is None else { fail("invalid stored settings") }
  activate(wan, lan, good)
  publish(good, 0)
  println("routing ready wan=\{wan} lan=\{lan}")
  let mut deadline = 0
  let (wired_window, wireless_window) = trial_windows(
    @env.get_env_var("OPENLEPUS_STATION"),
    @env.get_env_var("OPENLEPUS_TRIAL"),
  )
  println("trial windows wired=\{wired_window} wireless=\{wireless_window}")
  let mut current = good
  @async.with_task_group(group => {
    group.spawn_bg(() => monitor(() => current.gateway))
    group.spawn_bg(() => {
      wireless(wireless_window) catch {
        _ => {
          if @fs.exists("/run/wifi/status") {
            @fs.remove("/run/wifi/status")
          }
          println("wireless unavailable")
        }
      }
    })
    for ;; {
      @async.sleep(200)
      if deadline > 0 && uptime() >= deadline {
        activate(wan, lan, good)
        current = good
        deadline = 0
        publish(good, 0)
        println("settings restored")
      }
      if @fs.exists("/run/confirm") {
        let confirmation = @fs.read_text("/run/confirm")
        @fs.remove("/run/confirm")
        if deadline > uptime() &&
          confirmation == current.lan + " " + deadline.to_string() {
          @fs.write_text(saved + ".tmp", current.encode())
          @fs.rename(saved + ".tmp", saved)
          busy(["sync"])
          good = current
          deadline = 0
          publish(current, 0)
          println("settings committed")
        }
      }
      if @fs.exists("/run/trial") && deadline == 0 {
        let next = @model.Settings::decode(@fs.read_text("/run/trial"))
        if next.problem() is None {
          @async.sleep(400)
          try {
            @async.with_timeout(8000, () => activate(wan, lan, next))
            current = next
            deadline = uptime() + wired_window
            publish(current, deadline)
            println("settings pending")
            if !next.allow_http &&
              @env.get_env_var("OPENLEPUS_STATION") == Some("verify") {
              group.spawn_bg(() => {
                probe_station() catch {
                  _ => println("station probe failed")
                }
              })
            }
          } catch {
            _ => {
              activate(wan, lan, good)
              current = good
              deadline = 0
              publish(current, 0)
              println("settings apply failed, restored")
            }
          }
        }
        @fs.remove("/run/trial")
      }
    }
  })
}
