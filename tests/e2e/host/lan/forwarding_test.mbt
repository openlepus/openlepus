///|
fn flag(key : String) -> String {
  @env.get_env_var("OPENLEPUS_" + key).unwrap_or("")
}

///|
async fn forwarding_args(
  dir : String,
  cpus : String,
  installation : String,
) -> Array[String] {
  if installation != "" {
    assert_true(flag("SERVICES") is ("" | "combined"))
    let disk = dir + "/state.img"
    ignore(
      @process.run(
        "cp",
        ["--sparse=always", @lab.artifact(installation + "/factory.img"), disk],
        accepted_exit_code=c => c == 0,
      ),
    )
    let kernel = flag("DIRECT_EFI")
    let args = [
      "-machine",
      "virt,accel=tcg,acpi=off",
      "-cpu",
      "cortex-a57",
      "-m",
      "512M",
      "-nodefaults",
      "-no-user-config",
      "-display",
      "none",
      "-monitor",
      "none",
      "-serial",
      "stdio",
      "-device",
      "virtio-rng-device",
      "-smp",
      cpus,
      "-bios",
      flag("EFI"),
      "-drive",
      "file=" + disk + ",format=raw,if=none,id=state",
      "-device",
      @lab.installed_drive(direct=kernel != ""),
    ]
    if kernel != "" {
      args.append(["-kernel", kernel])
    }
    return args
  }
  router_args(dir, "")
}

///|
async test "first wired NAT round trip on cold boot and reboot" {
  let count = @string.parse_int(
    @env.get_env_var("OPENLEPUS_BOOT_RUNS").unwrap_or("1"),
  )
  assert_true(count >= 1 && count <= 100)
  let cpus = @lab.router_cpus()
  let efi = flag("EFI") != ""
  let direct = flag("DIRECT_EFI") != ""
  assert_true(!direct || efi)
  let path = if direct {
    "Direct EFI"
  } else if efi {
    "EFI"
  } else {
    "Direct Linux"
  }
  assert_eq(flag("LAYOUT"), "", msg="Historical layout controls have retired")
  let profile = [path, cpus + " vCPU", flag("TEST_EMULATOR")]
    .filter(s => s != "")
    .join(" · ")
  let managed = efi && flag("LAB_REFERENCE") != "1"
  let installation = if !efi {
    ""
  } else {
    (if direct { "direct" } else { "efi" }) +
    (if managed { "" } else { "-lab-reference" })
  }
  let rows : Array[(String, Map[String, Int32])] = []
  defer @async.protect_from_cancel(() => {
    let summary = @shared.forwarding_summary(path, rows, profile)
    println(summary)
    if @env.get_env_var("GITHUB_STEP_SUMMARY") is Some(file) {
      @fs.write_text(file, summary, append=true)
    }
  })
  for _ in 0..<count {
    @lab.isolated(timeout=200000, (group, dir) => {
      let trace = @shared.new_forwarding()
      let port = if managed { @lab.free_port() } else { "" }
      let now = () => @async.now().to_double()
      async fn peer(
        role : String,
        name : String,
        mac : String,
      ) -> @lab.Console {
        let relay = managed && role == "client"
        let args = @lab.qemu(
          @lab.artifact("lab.sqfs"),
          "OPENLEPUS_STATION=verify OPENLEPUS_ROLE=" +
          role +
          " OPENLEPUS_FORWARDING=1" +
          (if relay {
            " OPENLEPUS_FORWARDING_RELAY=1 OPENLEPUS_ORIGIN=verify"
          } else {
            ""
          }),
        )
        @lab.link(
          args,
          name,
          mac,
          "server=on,addr.type=unix,addr.path=" + dir + "/" + name,
        )
        if relay {
          args.append([
            "-netdev",
            "user,id=host,restrict=on,hostfwd=tcp:127.0.0.1:" +
            port +
            "-10.0.2.15:443",
            "-device",
            "virtio-net-device,netdev=host,mac=52:54:00:00:03:01",
          ])
        }
        @lab.console(group, args, on_line=line => {
          ignore(@shared.observe(trace, role, line, now()))
        })
      }
      let upstream = peer("upstream", "wan", "01:02")
      defer @async.protect_from_cancel(() => upstream.machine.stop())
      let client = peer("client", "lan", "02:02")
      defer @async.protect_from_cancel(() => client.machine.stop())
      upstream.milestones(["forwarding upstream ready"])
      let ready = ["forwarding client ready", "forwarding down 1"]
      if managed {
        ready.push("relay ready")
      }
      client.milestones(ready)
      let args = forwarding_args(dir, cpus, installation)
      for (name, mac) in [("wan", "01:01"), ("lan", "02:01")] {
        @lab.link(
          args,
          name,
          mac,
          "server=off,addr.type=unix,addr.path=" + dir + "/" + name,
        )
      }
      @shared.begin_boot(trace, "cold", now())
      let router = @lab.console(group, args, on_line=line => {
        ignore(@shared.observe(trace, "router", line, now()))
      })
      defer @async.protect_from_cancel(() => router.machine.stop())
      async fn sample(phase : String) -> Unit {
        defer rows.push((phase, @shared.forwarding_times(trace)))
        ignore(router.until("^routing ready "))
        @async.with_timeout(10000, () => {
          while !@shared.connected(trace) {
            ignore(client.until("^forwarding up "))
          }
        })
        let times = @shared.forwarding_times(trace)
        for stage in @shared.stages(path) {
          let key = stage[0]
          assert_true(times.contains(key), msg=phase + " missing " + key)
          if key != "forwarded" {
            for dep in stage[1:] {
              assert_true(
                times[dep] <= times[key],
                msg=key + " preceded " + dep,
              )
            }
          }
        }
      }
      sample("cold")
      if managed {
        @lab.build_probe()
        let ca = @lab.artifact(installation + "/admin/server.crt")
        let pin = @lab.check_https(dir, port, ca, true)
        @lab.run_browser(
          group,
          [
            "run", "routing", "--target", "js", "--deny-warn", "--", "forwarding",
            port, "70000",
          ],
          { "OPENLEPUS_PIN": pin },
          (endpoint, cmd) => {
            assert_eq(endpoint, "/routing")
            if cmd == "https" {
              return @lab.check_https(dir, port, ca, false, firmware=true)
            }
            assert_eq(cmd, "warm")
            @shared.begin_boot(trace, "warm", now())
            ""
          },
        )
      } else {
        @shared.begin_boot(trace, "warm", now())
        router.send("reboot")
      }
      sample("warm")
    })
  }
}
