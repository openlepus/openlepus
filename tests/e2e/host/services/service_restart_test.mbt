///|
async fn observed_init(dir : String) -> String {
  let path = @lab.artifact("device/boot.cpio")
  let image = @fs.read_binary(path)
  ignore(@lab.identity("device", image, []))
  ignore(
    @process.run(
      "clang",
      [
        "--target=aarch64-linux-musl",
        "-fuse-ld=lld",
        "-Os",
        "-fno-builtin",
        "-fno-stack-protector",
        "-nostdlib",
        "-static",
        "-Wl,-e,_start",
        "tests/e2e/restart-census.c",
        "-o",
        dir + "/observer",
      ],
      cwd=@lab.root,
      accepted_exit_code=c => c == 0,
    ),
  )
  @fs.mkdir(dir + "/sbin")
  ignore(
    @process.run(
      "install",
      [
        "-m",
        "755",
        @lab.artifact("aarch64/lepus-maintenance"),
        dir + "/sbin/service",
      ],
      accepted_exit_code=c => c == 0,
    ),
  )
  @fs.write_text(dir + "/files", "observer\nsbin/service\n")
  let overlay = @process.run(
    "cpio",
    ["-o", "-H", "newc", "--owner=0:0", "--quiet"],
    cwd=dir,
    stdin=FromFile(dir + "/files"),
    stdout=Collect,
    accepted_exit_code=c => c == 0,
  ).stdout_binary()
  @fs.write_binary(dir + "/observed.cpio", overlay)
  ignore(
    @process.run("mkfs.ext4", ["-q", "-F", dir + "/state.img", "24M"], accepted_exit_code=c => {
      c == 0
    }),
  )
  @lab.pack_root(dir + "/observed.sqfs", [path, dir + "/observed.cpio"])
}

///|
struct Census {
  starts : Array[String]
  exits : Array[String]
  killed : Array[String]
  owners : Array[String]
  aux : Array[(String, String)]
  workers : Array[(String, String)]
  cli : Array[String]
  locks : Array[String]
}

///|
fn Census::observe(self : Census, line : String) -> Unit {
  let words = line.split(" ").to_array()
  fn val(token : StringView) {
    token.split("=").last().unwrap().to_owned()
  }
  match words {
    ["init:", "started", id] => self.starts.push(val(id))
    ["init:", "owner", id] => self.owners.push(val(id))
    ["init:", "reaped", id, status, ..] => {
      self.exits.push(val(id))
      if status == "status=137" {
        self.killed.push(val(id))
      }
    }
    ["RESTART-CENSUS", dns, dhcp] => self.workers.push((val(dns), val(dhcp)))
    ["RESTART-AUX", https, ntp] => self.aux.push((val(https), val(ntp)))
    ["RESTART-CLI", _] | ["RESTART-UNPRIV", "DENIED"] => self.cli.push(line)
    ["Restart", "lan-dnsd:", "busy"] => self.cli.push("RESTART-CLI DETAIL BUSY")
    ["RESTART-LOCK", _] => self.locks.push(line)
    _ => ()
  }
}

///|
async fn wait_for(condition : () -> Bool, timeout~ : Int32 = 10000) -> Unit {
  @async.with_timeout(timeout, () => {
    while !condition() {
      @async.sleep(50)
    }
  })
}

///|
async fn restart_session(group : @async.TaskGroup, dir : String) -> Unit {
  let image = observed_init(dir)
  let switch_listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer switch_listener.close()
  let switch_port = switch_listener.local_addr().port.to_string()
  let state : Census = {
    starts: [],
    exits: [],
    killed: [],
    owners: [],
    aux: [],
    workers: [],
    cli: [],
    locks: [],
  }
  let wan = @lab.free_port()
  let router = @lab.console(
    group,
    [
      ..linux(
        image, "init=/observer OPENLEPUS_ROLE=router OPENLEPUS_WAN=eth1 OPENLEPUS_LAN=eth0",
      ),
      "-smp",
      @env.get_env_var("OPENLEPUS_ROUTER_CPUS").unwrap_or("1"),
      ..nic("wan", wan, "11:01"),
      ..nic("switch", switch_port, "12:01", listen=false),
      "-drive",
      "file=" + dir + "/state.img,format=raw,if=none,id=state",
      "-device",
      "virtio-blk-device,drive=state",
    ],
    on_line=line => state.observe(line),
  )
  defer @async.protect_from_cancel(() => router.machine.stop())
  ignore(router.until("^routing ready wan=eth1 lan=eth0$"))
  wait_for(() => !state.workers.is_empty())
  let peer = @lab.qemu(
    @lab.artifact("lab.sqfs"),
    "OPENLEPUS_STATION=verify OPENLEPUS_ROLE=upstream OPENLEPUS_FORWARDING=1",
  )
  peer.append(nic("wan", wan, "11:02", listen=false))
  let upstream = @lab.console(group, peer)
  defer @async.protect_from_cancel(() => upstream.machine.stop())
  ignore(upstream.until("^forwarding upstream ready$"))
  @network.relay(
    group,
    switch_listener,
    [@network.client(10), @network.client(11)],
    (client, _, port) => {
      let link = @network.Link::new(
        client,
        b"\x52\x54\x00\x00\x12\x01",
        ethernet_id=true,
      )
      let ip = link.bind(10, "Desk")
      let phone = link.bind(11, "Phone")
      assert_not_eq(ip, phone)
      link.lookup(10, ip, "phone", Some(phone))
      link.lookup(11, phone, "desk", Some(ip))
      let ca = @lab.artifact("device/server.crt")
      let pin = @lab.check_https(dir, port, ca, true)
      @lab.build_probe()
      // A single reader owns both clients. Keep NAT active across Web
      // operations and take the stream for explicit recovery checks.
      let reader = @async.Mutex()
      let mut sent = 0UL
      let mut replies = 0UL
      let mut worst = 0L
      async fn forward() {
        let start = @async.now()
        sent += 1UL
        link.forward(11, phone, sent)
        replies += 1UL
        worst = worst.max(@async.now() - start)
      }
      defer println(
        "restart NAT sent=\{sent} replies=\{replies} max_ms=\{worst}",
      )
      forward()
      @async.with_task_group(probes => {
        probes.spawn_bg(no_wait=true, () => {
          for ;; {
            @async.sleep(250)
            reader.acquire()
            defer reader.release()
            forward()
          }
        })
        @lab.run_browser(
          group,
          [
            "run", "routing", "--target", "js", "--deny-warn", "--", "restart", port,
            "155000",
          ],
          {
            "OPENLEPUS_PIN": pin,
            "OPENLEPUS_PHONE": "10.42.0." + phone[3].to_string(),
            "OPENLEPUS_ADDRESS": "10.42.0." + ip[3].to_string(),
          },
          (path, cmd) => {
            guard path == "/routing" else { fail("unexpected restart route") }
            if cmd == "https" {
              return @lab.check_https(dir, port, ca, false, card=true)
            }
            state.check(router, cmd)
            reader.acquire()
            defer reader.release()
            forward()
            if cmd is ("dhcp" | "restored" | "web-network" | "cli-network") {
              assert_eq(link.request(10, "Desk", 3, Some(ip), unicast=true), ip)
            }
            if cmd
              is ("dns"
              | "cli-dns"
              | "manager"
              | "cli-manager"
              | "restored"
              | "web-network"
              | "cli-network") {
              assert_eq(
                link.request(11, "Phone", 3, Some(phone), unicast=true),
                phone,
              )
            }
            link.lookup(10, ip, "phone", Some(phone))
            link.lookup(11, phone, "desk", Some(ip))
            ""
          },
        )
        reader.acquire()
        defer reader.release()
        forward()
        assert_eq(sent, replies)
      })
    },
  )
}

///|
async test "requested LAN restarts preserve independent DNS and DHCP clients" {
  let release = @lab.reserve(Routing)
  defer release()
  let dir = @fs.tmpdir(prefix="restart-lan-")
  defer @async.protect_from_cancel(() => @fs.remove(dir, recursive=true))
  @async.with_timeout(165000, () => {
    @async.with_task_group(group => restart_session(group, dir))
  })
}

///|
async fn Census::check(
  self : Census,
  router : @lab.Console,
  cmd : String,
) -> Unit {
  async fn cli(key : String, expected : Array[String]) -> Unit {
    self.cli.clear()
    router.send(key)
    wait_for(() => self.cli.length() >= expected.length(), timeout=18000)
    assert_eq(self.cli, expected)
  }
  let first = self.workers[0]
  match cmd {
    "lock" => {
      router.send("l")
      wait_for(() => !self.locks.is_empty())
      assert_eq(self.locks, ["RESTART-LOCK HELD"])
      return
    }
    "busy" => return cli("b", ["RESTART-CLI DETAIL BUSY", "RESTART-CLI BUSY"])
    "release" => {
      router.send("x")
      wait_for(() => self.locks.length() >= 2)
      assert_eq(self.locks, ["RESTART-LOCK HELD", "RESTART-LOCK RELEASED"])
      return
    }
    "dns" => {
      wait_for(() => self.workers.last().unwrap().0 != first.0)
      assert_eq(self.workers.last().unwrap().1, first.1)
    }
    "dhcp" => {
      wait_for(() => self.workers.last().unwrap().1 != first.1)
      assert_eq(self.workers.last().unwrap().0, self.workers[1].0)
    }
    "cli-dns" => {
      let old = self.workers.last().unwrap()
      cli("r", ["RESTART-CLI PASS"])
      wait_for(() => self.workers.last().unwrap().0 != old.0)
      assert_not_eq(self.workers.last().unwrap().0, first.0)
      assert_eq(self.workers.last().unwrap().1, old.1)
    }
    "denied" => {
      let n = self.workers.length()
      cli("u", ["RESTART-UNPRIV DENIED"])
      @async.sleep(500)
      for row in self.workers[n:] {
        assert_eq(row, self.workers[n - 1])
      }
      assert_eq(self.starts.length(), 1)
    }
    "manager" => {
      assert_eq(self.starts.length(), 2)
      assert_true(self.exits.contains(self.starts[0]))
    }
    "cli-manager" | "trial" => {
      cli("m", ["RESTART-CLI PASS"])
      let n = if cmd == "trial" { 4 } else { 3 }
      assert_eq(self.starts.length(), n)
      assert_true(self.killed.contains(self.starts[n - 2]))
      assert_eq(self.owners.length(), 1)
      if cmd == "cli-manager" {
        assert_eq(self.aux.length(), 1)
      }
    }
    "pending" => {
      ignore(router.until("^settings pending$"))
      wait_for(() => self.workers.length() >= 5)
      assert_eq(self.workers.length(), 5)
      assert_eq(self.workers[4].0, self.workers[3].0)
      assert_eq(self.aux.length(), 5)
    }
    "restored" => {
      ignore(router.until("^settings restored$", timeout=65000))
      wait_for(() => self.workers.length() >= 6)
      assert_eq(self.workers.length(), 6)
      assert_eq(self.workers[5].0, self.workers[3].0)
      assert_eq(self.aux.length(), 5)
      assert_eq(self.owners.length(), 1)
    }
    "web-network" | "cli-network" => {
      let count = if cmd == "web-network" { 2 } else { 3 }
      if cmd == "cli-network" {
        cli("c", ["RESTART-CLI PASS"])
      }
      assert_eq(self.owners.length(), count)
      assert_true(self.exits.contains(self.owners[count - 2]))
      assert_eq(self.starts.length(), 4)
    }
    "web-ntp" | "web-https" | "cli-ntp" | "cli-https" => {
      let count = ["web-ntp", "web-https", "cli-ntp", "cli-https"]
        .search(cmd)
        .unwrap() +
        1
      let https = cmd.has_suffix("https")
      if cmd.has_prefix("cli-") {
        cli(if https { "h" } else { "n" }, ["RESTART-CLI PASS"])
      }
      wait_for(() => self.aux.length() > count, timeout=5000)
      assert_eq(self.aux.length(), count + 1)
      let before = self.aux[count - 1]
      let after = self.aux[count]
      assert_eq(before.0 != after.0, https)
      assert_eq(before.1 != after.1, !https)
      assert_eq(self.workers.last().unwrap(), self.workers[3])
      assert_eq(self.starts.length(), 3)
      assert_eq(self.owners.length(), 1)
    }
    _ => fail("unknown restart step")
  }
}
