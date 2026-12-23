///|
fn flag(key : String) -> String {
  @env.get_env_var("OPENLEPUS_" + key).unwrap_or("")
}

///|
async fn forwarding_args(
  dir : String,
  cpus : String,
  installation : String,
  layout : String,
) -> Array[String] {
  if installation != "" {
    assert_true(flag("SERVICES") is ("" | "combined") && layout == "")
    let disk = dir + "/state.img"
    ignore(
      @process.run(
        "cp",
        ["--sparse=always", @lab.artifact(installation + "/factory.img"), disk],
        accepted_exit_code=c => c == 0,
      ),
    )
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
      "virtio-blk-device,drive=state",
    ]
    if flag("DIRECT_EFI") != "" {
      args.append(["-kernel", flag("DIRECT_EFI")])
    }
    return args
  }
  if layout == "" {
    return router_args(dir, "")
  }
  assert_true(
    layout
    is ("separate"
    | "family"
    | "single"
    | "separate-init"
    | "family-init"
    | "single-init"),
  )
  assert_eq(@lab.profile(), "combined")
  let args = @lab.qemu(
    @lab.artifact("layouts/" + layout + "/boot.cpio"),
    "OPENLEPUS_ROLE=router mac80211_hwsim.radios=0 OPENLEPUS_WAN=eth1 OPENLEPUS_LAN=eth0",
  )
  let i = args.search("-append").unwrap() + 1
  args[i] = args[i].replace_all(old="rdinit=/init", new="rdinit=/observer")
  args.append(["-smp", cpus])
  @lab.state_disk(args, dir)
  args
}

///|
async test "first wired NAT round trip on cold boot and reboot" {
  let count = @string.parse_int(
    @env.get_env_var("OPENLEPUS_BOOT_RUNS").unwrap_or("1"),
  )
  assert_true(count >= 1 && count <= 100)
  let cpus = @env.get_env_var("OPENLEPUS_ROUTER_CPUS").unwrap_or("1")
  assert_true(cpus is ("1" | "2" | "3" | "4"))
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
  let layout = flag("LAYOUT")
  let profile = [path, layout, cpus + " vCPU", flag("TEST_EMULATOR")]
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
    isolated(timeout=200000, (group, dir) => {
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
          @lab.artifact("lab.cpio"),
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
      let args = forwarding_args(dir, cpus, installation, layout)
      for (name, mac) in [("wan", "01:01"), ("lan", "02:01")] {
        @lab.link(
          args,
          name,
          mac,
          "server=off,addr.type=unix,addr.path=" + dir + "/" + name,
        )
      }
      @shared.begin_boot(trace, "cold", now())
      let mut admin = false
      let router = @lab.console(group, args, on_line=line => {
        if line == "OpenLepus OS  manager ready" {
          admin = true
        }
        ignore(@shared.observe(trace, "router", line, now()))
      })
      defer @async.protect_from_cancel(() => router.machine.stop())
      async fn sample(phase : String) -> Unit {
        defer rows.push((phase, @shared.forwarding_times(trace)))
        ignore(router.until("^routing ready "))
        if layout != "" && !admin {
          ignore(router.until("^OpenLepus OS  manager ready$"))
        }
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
        if layout != "" {
          layout_snapshot(router, layout)
        }
      }
      sample("cold")
      admin = false
      if managed {
        build_probe()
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

///|
#derive(FromJson)
priv struct LayoutRole {
  path : String
  parent : String?
  fixture : Bool?
}

///|
#derive(FromJson)
priv struct LayoutPlan {
  layout : String
  roles : Map[String, LayoutRole]
}

///|
async fn layout_snapshot(vm : @lab.Console, layout : String) -> Unit {
  let plan : LayoutPlan = @json.from_json(
    @json.parse(@utf8.decode(@lab.load("layouts/" + layout + "/manifest.json"))),
  )
  assert_eq(plan.layout, layout)
  let names = ["init", "network", "manager", "dhcp", "dns", "https"]
  assert_eq(plan.roles["https"].parent, Some("network"))
  assert_eq(plan.roles["https"].path, plan.roles["manager"].path)
  assert_eq(plan.roles["https"].fixture, Some(false))
  @async.with_timeout(18000, () => {
    for ;; {
      let mut complete = false
      let children : Map[String, Map[String, String]] = Map([])
      vm.send("snapshot")
      for ;; {
        let line = vm.until("^MC1 ", timeout=5000)
        if line.has_prefix("MC1 retry") {
          break
        }
        assert_false(line.has_prefix("MC1 error"))
        let fields : Map[String, String] = Map([])
        for part in line.split(" ") {
          if part.split_once("=") is Some((k, v)) {
            fields[k.to_owned()] = v.to_owned()
          }
        }
        if line.has_prefix("MC1 role=") {
          let role = fields["role"]
          assert_true(names.contains(role) && !children.contains(role))
          children[role] = fields
          continue
        }
        if !line.has_prefix("MC1 snapshot ") {
          continue
        }
        assert_eq(fields["layout"], layout)
        assert_eq(children.length(), names.length())
        assert_eq(children["init"]["pid"], "1")
        assert_true(
          @string.parse_int(fields["dnsmasq"]) > 1 &&
          @string.parse_int(fields["provider"]) > 0,
        )
        let mut total = 0
        for name in names {
          let child = children[name]
          let spec = plan.roles[name]
          assert_eq(child["exe"], spec.path)
          assert_eq(
            child["ppid"],
            if spec.parent is Some(parent) {
              children[parent]["pid"]
            } else {
              "0"
            },
          )
          let uid = if name == "https" {
            "65534"
          } else if spec.fixture == Some(true) {
            if name == "dhcp" {
              "65532"
            } else {
              "65533"
            }
          } else {
            "0"
          }
          assert_eq(child["uid"], uid)
          assert_eq(child["gid"], uid)
          assert_eq(child["nnp"], if name == "init" { "0" } else { "1" })
          assert_true(@string.parse_int64(child["inode"]) > 0L)
          assert_true(@string.parse_int(child["pss"]) > 0)
          total += @string.parse_int(child["pss"])
          assert_true(child["pid"] != fields["dnsmasq"])
          for other in names {
            assert_eq(child["pid"] == children[other]["pid"], name == other)
            assert_eq(
              child["inode"] == children[other]["inode"],
              spec.path == plan.roles[other].path,
            )
          }
        }
        assert_eq(total.to_string(), fields["total"])
        complete = true
        println("verified " + layout + " roles, total PSS " + total.to_string())
        break
      }
      if complete {
        break
      }
      @async.sleep(150)
    }
  })
}
