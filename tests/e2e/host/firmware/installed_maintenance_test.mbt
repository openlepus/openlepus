///|
priv struct Uart {
  mut text : String
  mut cursor : Int32
  changed : @aqueue.Queue[Bool]
}

///|
fn Uart::new() -> Uart {
  { text: "", cursor: 0, changed: @aqueue.Queue(kind=DiscardOldest(1)), }
}

///|
fn Uart::append(self : Uart, chunk : String) -> Unit {
  // Only the reader waits. Coalesce notifications, never the buffered text.
  self.text += chunk
  if self.text.length() > 262144 {
    let drop = self.text.length() - 131072
    self.text = self.text[drop:].to_owned()
    self.cursor = (self.cursor - drop).max(0)
  }
  ignore(try! self.changed.try_put(true))
}

///|
async fn Uart::expect(self : Uart, marker : String) -> String {
  guard @async.with_timeout_opt(30000, () => {
      for ;; {
        if self.text[self.cursor:].find(marker) is Some(i) {
          let start = self.cursor
          self.cursor += i + marker.length()
          break self.text[start:self.cursor].to_owned()
        }
        ignore(self.changed.get())
      }
    })
    is Some(text) else {
    let pending = self.text.length() - self.cursor
    let routed = self.text.contains("routing ready")
    fail(
      "missing installed UART marker \{marker} (pending chars=\{pending}, routing ready=\{routed})",
    )
  }
  text
}

///|
async fn Uart::enter(self : Uart, router : @lab.Console) -> Unit {
  ignore(self.expect("Press Enter to open the demo shell"))
  router.send("")
  ignore(self.expect("lepus> "))
}

///|
async fn Uart::command(
  self : Uart,
  router : @lab.Console,
  cmd : String,
  marker : String,
) -> String {
  router.send(cmd)
  ignore(self.expect(marker))
  self.expect("lepus> ")
}

///|
async fn Uart::log_only(self : Uart, router : @lab.Console) -> Unit {
  self.cursor = self.text.length()
  router.send("OPENLEPUS_UART_INPUT_SENTINEL")
  @async.sleep(2000)
  for
    key in [
      "OPENLEPUS_UART_INPUT_SENTINEL", "Press Enter to open the demo shell", "login: ",
      "Password: ", "lepus> ",
    ] {
    assert_false(self.text[self.cursor:].contains(key))
  }
}

///|
async fn installed_shell(
  timeout : Int32,
  action : async (Board, Uart) -> Unit,
) -> Unit {
  if !enabled(
      shell_profile != "",
      "installed maintenance or development profile",
    ) {
    return
  }
  board(b => @async.with_timeout(timeout, () => action(b, Uart::new())))
}

///|
async fn catalog(release : String, profile : String) -> @shared.Archive {
  let a = @shared.open_archive(archive(release))
  @lab.check_catalog(a, profile, "installed-init", !direct)
  a
}

///|
async test "installed shell enters lsh without a password" {
  installed_shell(120000, (b, uart) => {
    let data = archive("factory")
    let a = @shared.open_archive(data)
    @lab.check_catalog(a, shell_profile, "installed-init", !direct)
    let signed = a.paths()
    let seed = @shared.open_archive(region(b.disk, 65536, 65536)).paths()
    for
      name in [
        "usr/bin/openssl", "usr/lib/libcrypto.so.3", "usr/lib/libssl.so.3",
      ] {
      assert_eq(signed.contains(name), !direct)
    }
    assert_false(seed.contains("etc/lepus-serial-credential"))
    for name in ["bin/lsh", "etc/securetty", "etc/lepus-native-shell"] {
      assert_true(signed.contains(name) && !seed.contains(name))
    }
    for
      name in [
        "etc/lepus-serial-credential", "bin/busybox", "bin/sh", "lab", "router",
      ] {
      assert_false(signed.contains(name))
    }
    let links = [
      "sbin/lepus", "bin/lsh", "bin/status", "sbin/network", "sbin/manager", "sbin/httpd",
      "sbin/dhcpd", "sbin/dnsd", "sbin/ntpd",
    ]
    @fs.write_binary(b.dir + "/system", data)
    ignore(run("cpio", ["-id", "--quiet", "-F", "system", ..links], cwd=b.dir))
    let inode = run("stat", ["-c", "%d:%i", "sbin/lepus"], cwd=b.dir)
    for name in links {
      assert_eq(run("stat", ["-c", "%d:%i", name], cwd=b.dir), inode)
    }
    assert_true(
      @fs.read_binary(b.dir + "/sbin/lepus") ==
      @lab.load("aarch64/lepus-" + shell_profile),
    )
    let router = b.boot("router", on_chunk=s => uart.append(s))
    uart.enter(router)
    ignore(uart.command(router, "version", "OpenLepus factory"))
    ignore(uart.command(router, "status", "Executable: /bin/lsh"))
    ignore(router.until("routing ready"))
    for
      (cmd, marker) in [
        (
          "status media",
          "Installation media (read-only sample): " +
          (if direct { "recognized" } else { "unsupported" }),
        ),
        ("ls /proc", "meminfo"),
        ("cat /proc/meminfo", "MemTotal:"),
        ("tail /proc/1/net/route", "Iface"),
      ] {
      ignore(uart.command(router, cmd, marker))
    }
    @async.with_timeout(10000, () => {
      for ;; {
        let output = uart.command(router, "ps", "PID\tPPID\t")
        let roles : Map[String, (Int32, Int32)] = Map([])
        let ids = []
        for line in output.split("\n") {
          let cols = line.trim().split("\t").to_array()
          let role = cols.last().unwrap().to_owned()
          if cols.length() >= 4 &&
            role
            is ("manager" | "network" | "dhcpd" | "ntpd" | "httpd" | "dnsd") {
            let pid = @string.parse_int(cols[0])
            assert_false(roles.contains(role) || ids.contains(pid))
            roles[role] = (pid, @string.parse_int(cols[1]))
            ids.push(pid)
          }
        }
        if roles.length() == 6 {
          for name, entry in roles {
            assert_eq(
              entry.1,
              if name is ("network" | "manager") {
                1
              } else {
                roles["network"].0
              },
            )
          }
          break
        }
        @async.sleep(150)
      }
    })
    router.send("exit")
    uart.enter(router)
    assert_false(
      uart.text.contains("login: ") || uart.text.contains("Password: "),
    )
  })
}

///|
async test "production remains log-only after switching from a shell image" {
  installed_shell(120000, (b, uart) => {
    let entries = catalog("test-2", "production").paths()
    for
      name in [
        "bin/lsh", "bin/busybox", "etc/securetty", "etc/lepus-native-shell", "etc/lepus-serial-credential",
      ] {
      assert_false(entries.contains(name))
    }
    patch(b.disk, slot_a, @fs.read_binary(image("test-2.olst"))[256:])
    let router = b.boot("router", on_chunk=s => uart.append(s))
    ignore(router.until("routing ready"))
    uart.log_only(router)
  })
}

///|
async fn shell_web(transition : Bool) -> Unit {
  installed_shell(if transition { 240000 } else { 150000 }, (b, uart) => {
    let switch_port = @lab.free_port()
    let router = b.boot("router", on_chunk=s => uart.append(s), switch_port~)
    // Charge cold boot to the router readiness deadline. The UART observer
    // retains an earlier prompt independently of the console line queue.
    ignore(router.until("routing ready"))
    if !transition {
      uart.enter(router)
    }
    ignore(router.until("^trial windows wired=30$"))
    let upstream = b.boot("upstream")
    let mut probes = 0
    let mut changing = false
    let mut lease = ""
    @network.relay(
      b.group,
      switch_port,
      b.port,
      [@network.client(10)],
      installed=true,
      check_lease=true,
      on_line=line => {
        if line == "probe source=192.0.2.2" {
          probes += 1
        }
        if line.contains("lease discovery") {
          changing = true
        }
        if line.has_prefix("lease=") {
          changing = line != lease
          lease = line
        }
        if line == "relay ready" {
          changing = false
        }
      },
      (socket, client) => {
        ignore(upstream.until("upstream ready, WAN management denied"))
        ignore(client.until("^probe source=192.0.2.2$"))
        let link = @network.Link::new(
          socket,
          b"\x52\x54\x00\x00\x02\x01",
          ethernet_id=true,
        )
        let mut ip = b""
        let pending : Ref[Upload?] = Ref(None)
        defer (if pending.val is Some(upload) { upload.close() })
        let seed = region(b.disk, 65536, 65536)
        async fn check_slot(offset : Int32, release : String) -> Unit {
          let body = @fs.read_binary(image(release + ".olst"))[256:]
          assert_true(body.length() > 512 && body.length() <= 48 * mib)
          assert_true(
            region(b.disk, offset, body.length())[:] == body,
            msg="installed slot differs from " + release,
          )
        }
        if transition {
          check_slot(slot_a, "factory")
        }
        b.browser(if transition { "transition" } else { "write-gate" }, cmd => {
          println("installed " + cmd)
          match cmd {
            "partial" | "cut" => b.update(cmd, pending, release="test-3")
            "manager" | "network" | "lan-dnsd" => {
              let marker = "Restart " +
                cmd +
                (if cmd == "lan-dnsd" { ": busy" } else { ": unavailable" })
              ignore(uart.command(router, "service restart " + cmd, marker))
            }
            "seed" => assert_true(region(b.disk, 65536, 65536) == seed)
            "trial-b" | "boot-b" | "trial-a" => {
              ignore(
                router.until(
                  selected(
                    if cmd == "trial-a" {
                      "A"
                    } else {
                      "B"
                    },
                    if cmd == "boot-b" {
                      0
                    } else {
                      1
                    },
                  ),
                  timeout=90000,
                ),
              )
              ignore(router.until("routing ready"))
            }
            "relay" =>
              @async.with_timeout(45000, () => {
                while changing {
                  @async.sleep(25)
                }
              })
            "production" => {
              assert_true(region(b.disk, 65536, 65536) == seed)
              check_slot(slot_a, "factory")
              check_slot(slot_b, "test-2")
              uart.log_only(router)
            }
            "bind" => {
              ip = link.bind(10, "Desk")
              link.lookup(10, ip, "desk", Some(ip))
            }
            "renew" => {
              link.lookup(10, ip, "desk", Some(ip))
              assert_eq(link.request(10, "Desk", 3, Some(ip), unicast=true), ip)
              link.lookup(10, ip, "desk", Some(ip))
              let count = probes
              @async.with_timeout(30000, () => {
                while probes == count {
                  @async.sleep(25)
                }
              })
              ignore(catalog("test-3", shell_profile))
            }
            "restored" => {
              assert_true(region(b.disk, 65536, 65536) == seed)
              check_slot(slot_a, "test-3")
              check_slot(slot_b, "test-2")
              uart.enter(router)
            }
            _ => fail("unknown maintenance step")
          }
          ""
        })
      },
    )
  })
}

///|
async test "installed UART wakes on split markers and keeps trailing data" {
  let uart = Uart::new()
  @async.with_timeout(1000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        uart.append("le")
        uart.append("pus> ready")
      })
      assert_eq(uart.expect("lepus> "), "lepus> ")
      assert_eq(uart.expect("ready"), "ready")
    })
  })
}

///|
async test "installed UART retains an early prompt across routing readiness" {
  let uart : Uart = Uart::new()
  uart.append("Press Enter to open the demo ")
  uart.append("shell\r\nrouting ready\r\n")
  assert_eq(
    uart.expect("Press Enter to open the demo shell"),
    "Press Enter to open the demo shell",
  )
  uart.append("lepus> ")
  assert_eq(uart.expect("lepus> "), "\r\nrouting ready\r\nlepus> ")
}

///|
async test "installed shell excludes restarts during a firmware update" {
  shell_web(false)
}

///|
async test "signed updates disable and restore the optional console" {
  shell_web(true)
}
