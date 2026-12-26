///|
async fn build_probe() -> Unit {
  ignore(
    run("moon", [
      "-C", "tests/e2e/browser", "build", "routing/probe", "--deny-warn",
    ]),
  )
}

///|
async test "Rescue reads the upload response without another animation frame" {
  build_probe()
  @async.with_task_group(group => {
    @lab.run_browser(
      group,
      [
        "run", "routing", "--target", "js", "--deny-warn", "--", "efi-probe", "0",
        "10000",
      ],
      {},
      (_, _) => fail("unexpected control request"),
    )
  })
}

///|
async fn Board::browser(
  self : Board,
  scenario : String,
  dispatch : async (String) -> String,
  rescue~ : Bool = false,
) -> Unit {
  let finish = @lab.timer("browser/" + scenario)
  defer finish()
  let pin = if rescue {
    ""
  } else {
    @lab.check_https(
      self.dir,
      self.port,
      image("admin/server.crt"),
      true,
      firmware=true,
    )
  }
  build_probe()
  @lab.run_browser(
    self.group,
    [
      "run",
      "routing",
      "--target",
      "js",
      "--deny-warn",
      "--",
      "efi-" + scenario,
      if rescue {
        self.rescue
      } else {
        self.port
      },
      "600000",
    ],
    {
      "OPENLEPUS_PIN": pin,
      "OPENLEPUS_IMAGES": image(""),
      "OPENLEPUS_TEMP": self.dir,
      "OPENLEPUS_BUILD_DIR": @lab.artifact(""),
    },
    (path, body) => {
      guard path == "/routing" else { fail("invalid browser control") }
      if body == "https" {
        return @lab.check_https(
          self.dir,
          self.port,
          image("admin/server.crt"),
          false,
          firmware=true,
          recovery=scenario == "rescue",
        )
      }
      dispatch(body)
    },
  )
}

///|
async fn Board::updated(self : Board, trial : Int32) -> Unit {
  let router = self.guests.get("router").unwrap()
  ignore(router.until(selected("B", trial)))
  let cmd = router.until("Kernel command line: ").split(" ").to_array()
  assert_true(
    cmd.contains("OPENLEPUS_SLOT=B") &&
    cmd.contains(("OPENLEPUS_TRY=" + trial.to_string())[:]),
  )
  ignore(router.until("routing ready"))
}

///|
async fn Board::dashboard(self : Board, action : String) -> Unit {
  let router = self.guests.get("router").unwrap()
  let connected = action is ("links" | "ports")
  let third = action == "ports"
  let route = router.until("routing ready")
  if third {
    guard route.split(" ").to_array() is [_, _, wan, lan] &&
      wan.strip_prefix("wan=eth") is Some(a) &&
      lan.strip_prefix("lan=eth") is Some(b) else {
      fail("missing port evidence")
    }
    assert_true(
      a != b &&
      (a == "2" || b == "2") &&
      (a == "0" || a == "1" || a == "2") &&
      (b == "0" || b == "1" || b == "2"),
    )
  }
  if connected {
    assert_eq(
      router.until("^trial windows wired="),
      if production {
        "trial windows wired=30"
      } else {
        "trial windows wired=30 wireless=30"
      },
    )
  }
  let upstream = self.boot("upstream", third~)
  let client = self.boot("client")
  if connected {
    ignore(client.lease())
  }
  ignore(client.until("^relay ready$"))
  if !connected {
    ignore(upstream.until("upstream ready"))
    if action != "rescue" {
      ignore(client.until("probe source=192"))
    }
  }
  let update = action == "repair" || (action == "links" && env("UPDATE") != "")
  if update {
    self.bad_uploads()
  }
  let pending : Ref[Upload?] = Ref(None)
  defer (if pending.val is Some(upload) { upload.close() })
  let peer : Ref[@lab.Peer?] = Ref(None)
  self.browser(action, command => {
    println("firmware step " + command)
    match command {
      "connected" => {
        ignore(upstream.until("upstream ready, WAN management denied"))
        if upgrade {
          router.milestones(["station associated", "station DHCP ready"])
        } else if production {
          if direct {
            ignore(router.until("persistent data mounted"))
          }
        } else if direct {
          router.milestones([
            "persistent data mounted", "simulated radios ready", "station associated",
            "station DHCP ready",
          ])
        } else {
          for
            line in [
              "simulated radios ready", "station associated", "station DHCP ready",
            ] {
            ignore(router.until(line))
          }
        }
        ignore(client.until("^probe source=192.0.2.2$"))
      }
      "disconnect" => upstream.machine.stop()
      "pending" => ignore(router.until("^settings pending$"))
      "commit" => {
        ignore(router.until("^settings committed$"))
        peer.val = Some(@lab.upstream(self.group, self.wan))
      }
      "renewed" =>
        @async.with_timeout(45000, () => {
          let p = peer.val.unwrap()
          while p.acks < 2 || p.echoes == 0 {
            @async.sleep(50)
          }
        })
      "reset" => {
        ignore(router.until(selected("A", 0)))
        ignore(router.until("factory reset complete"))
        ignore(router.until("routing ready"))
      }
      "trial" => {
        if direct {
          let peak = router
            .until("update: verified ")
            .replace_all(old="\t", new=" ")
            .split(" ")
            .filter(t => !t.is_empty())
            .to_array()
          guard peak
            is ["update:", "verified", count, "bytes", "VmHWM:", kib, "kB"] else {
            fail("missing memory measurement")
          }
          assert_eq(
            @string.parse_int(count),
            @fs.read_binary(image("test-2.olup")).length(),
          )
          let used = @string.parse_int(kib)
          assert_true(used > 0 && used < 12288)
        }
        self.updated(1)
      }
      "confirmed" => self.updated(0)
      "relay" =>
        @async.with_timeout(50000, () => {
          while self.changing {
            @async.sleep(25)
          }
        })
      _ => self.update(command, pending)
    }
    ""
  })
}

///|
async test "installed virtual board identifies ports with a third NIC" {
  if enabled(production, "production image") {
    board(b => {
      ignore(b.boot("router", third=true))
      b.dashboard("ports")
    })
  }
}

///|
async test "isolated IPv4 routing and HTTPS subscriptions" {
  board(
    b => {
      if direct && !install {
        b.history(true)
      }
      let router = b.boot("router")
      if install {
        b.recover(false)
      }
      ignore(router.until(selected("A", 0)))
      if !direct {
        assert_true(router.until("efi: EFI v").contains("."))
        assert_true(router.until("INITRD=0x").contains("efi:"))
      }
      ignore(router.until("init: ready pid=1"))
      b.dashboard("links")
      if direct && !install {
        router.machine.stop()
        b.history(false)
      }
    },
    blank=install,
  )
}

///|
async fn restore(action : String) -> Unit {
  if !enabled(
      recovery && (!direct || action != "repair"),
      "recovery profile supporting " + action,
    ) {
    return
  }
  board(b => {
    if action == "repair" {
      for offset in [slot_a, slot_b] {
        patch(b.disk, offset, Bytes::make(512, 0))
      }
    }
    if action == "reset" {
      b.seed(true)
    }
    if action == "rescue" {
      if !direct {
        let file = @fs.open(b.disk, mode=ReadOnly)
        defer file.close()
        assert_eq(file.size(), 193L * 1048576L)
        assert_true(region(b.disk, 145 * mib, 4) == b"OLST")
      }
      patch(b.disk, 4608, b"ROK!")
    }
    let before = b.identity()
    let slots = if action == "repair" { [] } else { b.slots() }
    if direct {
      b.history(true)
    }
    let mut router = b.boot("router")
    if action == "rescue" {
      if direct {
        ignore(router.until(banner))
        ignore(router.until("lwIP listening"))
        router.machine.stop()
        router = b.boot("router")
      } else {
        ignore(router.until("selected slot R"))
        if reference {
          ignore(router.until("routing ready"))
          router.send("reboot")
        } else {
          b.dashboard("rescue")
        }
      }
      ignore(router.until(selected("A", 0)))
      ignore(router.until("routing ready"))
      assert_true(region(b.disk, 4608, 512) == Bytes::make(512, 0))
    } else {
      ignore(
        router.until(selected(if action == "repair" { "R" } else { "A" }, 0)),
      )
      b.dashboard(action)
    }
    if action != "repair" {
      assert_true(b.slots() == slots)
    }
    assert_true(before == b.identity())
    if direct {
      router.machine.stop()
      b.history(false)
    }
  })
}

///|
async test "factory reset" {
  restore("reset")
}

///|
async test "one-shot Rescue" {
  restore("rescue")
}

///|
async test "repair from recovery slot" {
  restore("repair")
}
