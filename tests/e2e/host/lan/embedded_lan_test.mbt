///|
/// No user networking on the lease link. Boot the same state disk again
/// with a restricted management port only after the DNS answer is observed.
async test "standalone wired device serves DHCP, local names and HTTPS" {
  assert_eq(@lab.profile(), "combined")
  assert_true(@env.get_env_var("OPENLEPUS_SERVICES") is None)
  isolated(timeout=240000, (group, dir) => {
    let image = @lab.artifact("device/boot.cpio")
    assert_eq(
      @process.run("stat", ["-c", "%a", image], stdout=Collect)
      .stdout_text()
      .trim(),
      "600",
    )
    @lab.production(dir, "device", "device-init")
    let fingerprint = @lab.identity("device", @fs.read_binary(image), [])
    let cpus = @env.get_env_var("OPENLEPUS_ROUTER_CPUS").unwrap_or("1")
    assert_true(cpus is ("1" | "2" | "3" | "4"))
    async fn base(reuse : Bool) -> Array[String] {
      let args = @lab.qemu(
        image, "OPENLEPUS_ROLE=router mac80211_hwsim.radios=0 OPENLEPUS_WAN=eth1 OPENLEPUS_LAN=eth0",
      )
      args.append(["-smp", cpus])
      @lab.state_disk(args, dir, reuse~)
      args
    }
    async fn lease() -> String {
      let args = base(false)
      let listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
      defer listener.close()
      @lab.link(
        args,
        "wan",
        "11:01",
        "server=on,addr.type=unix,addr.path=" + dir + "/wan",
      )
      @lab.link(
        args,
        "lan",
        "12:01",
        "server=off,addr.type=inet,addr.host=127.0.0.1,addr.port=" +
        listener.local_addr().port.to_string(),
      )
      let device = @lab.console(group, args)
      defer @async.protect_from_cancel(() => device.machine.stop())
      ignore(device.until("^routing ready wan=eth1 lan=eth0$"))
      let socket = listener.accept()
      defer socket.close()
      let link = @network.Link::new(
        socket,
        b"\x52\x54\x00\x00\x12\x01",
        last=150,
        timeout=10000,
      )
      let ip = link.bind(10, "Desk")
      link.lookup(10, ip, "desk", Some(ip))
      link.quiet()
      "10.42.0." + ip[3].to_int().to_string()
    }
    let address = lease()
    let port = @lab.free_port()
    let wan = @lab.free_port()
    let args = base(true)
    @lab.link(
      args,
      "wan",
      "11:01",
      "server=on,addr.type=inet,addr.host=127.0.0.1,addr.port=" + wan,
    )
    args.append([
      "-netdev",
      "user,id=lan,restrict=on,net=10.42.0.0/24,hostfwd=tcp:127.0.0.1:" +
      port +
      "-10.42.0.1:443",
      "-device",
      "virtio-net-device,netdev=lan,mac=52:54:00:00:12:01",
    ])
    let roles = @shared.new_roles(true)
    let vm = @lab.console(group, args, on_line=line => {
      @shared.role_line(roles, line)
    })
    defer @async.protect_from_cancel(() => vm.machine.stop())
    vm.milestones([
      "routing ready wan=eth1 lan=eth0", "OpenLepus OS  manager ready",
    ])
    let ca = @lab.artifact("device/server.crt")
    let pin = @lab.check_https(dir, port, ca, true)
    assert_true(@shared.role_report(roles) != "")
    ignore(
      @process.run(
        "moon",
        ["-C", "tests/e2e/browser", "build", "routing/probe", "--deny-warn"],
        cwd=@lab.root,
        accepted_exit_code=c => c == 0,
      ),
    )
    let mut peer = None
    @lab.run_browser(
      group,
      [
        "run", "routing", "--target", "js", "--deny-warn", "--", "embedded", port,
        "210000",
      ],
      {
        "OPENLEPUS_PIN": pin,
        "OPENLEPUS_ADDRESS": address,
        "OPENLEPUS_FINGERPRINT": fingerprint,
      },
      (path, cmd) => {
        assert_eq(path, "/routing")
        match cmd {
          "https" => return @lab.check_https(dir, port, ca, false, card=true)
          "pending" => return vm.until("^settings pending$")
          "commit" => return vm.until("^settings committed$")
          "restore" => return vm.until("^settings restored$", timeout=65000)
          "upstream" =>
            peer = Some(
              @lab.upstream_connection(
                group,
                @socket.Tcp::connect(@socket.Addr::parse("127.0.0.1:" + wan)),
                silent_first=true,
              ),
            )
          "waiting" => assert_eq(peer.unwrap().acks, 0)
          "bound" => {
            let p = peer.unwrap()
            assert_true(p.unanswered >= 2 && p.unanswered <= 4)
            assert_true(
              p.first is Some(_) && p.next is Some(_) && p.first != p.next,
            )
            assert_true(p.acks > 0 && p.echoes > 0)
          }
          _ => fail("unexpected embedded command")
        }
        ""
      },
    )
  })
}
