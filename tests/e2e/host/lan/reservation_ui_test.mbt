///|
async test "wired guest reservations across two dashboard languages and a rollback" {
  assert_eq(@lab.profile(), "native")
  @lab.isolated(timeout=180000, (group, dir) => {
    let port = @lab.free_port()
    let args = @lab.qemu(
      @lab.wired_image(dir, services="native"),
      "OPENLEPUS_ROLE=router mac80211_hwsim.radios=0 OPENLEPUS_WAN=eth1 OPENLEPUS_LAN=eth0 OPENLEPUS_SERVICES=native",
    )
    @lab.state_disk(args, dir)
    management_port(args, @lab.free_port(), port)
    let vm = @lab.console(group, args)
    defer @async.protect_from_cancel(() => vm.machine.stop())
    vm.milestones([
      "routing ready wan=eth1 lan=eth0", "OpenLepus Router  manager ready",
    ])
    let pin = @lab.check_https(
      dir,
      port,
      @lab.artifact("wired/server.crt"),
      true,
    )
    @lab.build_probe()
    @lab.run_browser(
      group,
      [
        "run", "routing", "--target", "js", "--deny-warn", "--", "reservation-ui",
        port, "140000",
      ],
      { "OPENLEPUS_PIN": pin },
      (path, cmd) => {
        assert_eq(path, "/routing")
        if cmd == "https" {
          return @lab.check_https(
            dir,
            port,
            @lab.artifact("wired/server.crt"),
            false,
          )
        }
        if cmd == "profile" {
          return @lab.profile()
        }
        guard cmd.split("\n").map(x => x.to_owned()).to_array()
          is ["router", op, .. rest] else {
          fail(cmd)
        }
        vm.dispatch(op, rest)
      },
    )
  })
}
