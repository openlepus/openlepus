///|
async fn isolated(
  timeout~ : Int32 = 75000,
  run : async (@async.TaskGroup, String) -> Unit,
) -> Unit {
  let dir = @fs.tmpdir(prefix="openlepus-lan-")
  defer @async.protect_from_cancel(() => @fs.remove(dir, recursive=true))
  @async.with_timeout(timeout, () => {
    @async.with_task_group(group => run(group, dir))
  })
}

///|
async fn router_args(
  dir : String,
  extra : String,
  reuse~ : Bool = false,
) -> Array[String] {
  let cpus = @env.get_env_var("OPENLEPUS_ROUTER_CPUS").unwrap_or("1")
  guard cpus is ("1" | "2" | "3" | "4") else {
    fail("invalid router CPU count")
  }
  let profile = @lab.profile()
  let services = if profile == "combined" {
    ""
  } else {
    " OPENLEPUS_SERVICES=" + profile
  }
  let args = @lab.qemu(
    @lab.wired_image(dir, image="admin/router.cpio"),
    "OPENLEPUS_ROLE=router OPENLEPUS_STATION=verify " + extra + services,
  )
  args.append(["-smp", cpus])
  @lab.state_disk(args, dir, reuse~)
  args
}

///|
async fn wired_session(
  group : @async.TaskGroup,
  dir : String,
  scenario : String,
  clients~ : Array[Int32] = [1, 2],
  last~ : Byte = 151,
  check_lease~ : Bool = false,
  run : async (@lab.Console, @network.Link, String) -> String,
) -> Unit {
  let port = @lab.free_port()
  let switch_port = @lab.free_port()
  let args = router_args(dir, "mac80211_hwsim.radios=0")
  @lab.link(
    args,
    "wan",
    "01:01",
    "server=on,addr.type=unix,addr.path=" + dir + "/wan",
  )
  @lab.link(
    args,
    "switch",
    "02:01",
    "server=on,addr.type=inet,addr.host=127.0.0.1,addr.port=" + switch_port,
  )
  let router = @lab.console(group, args)
  defer @async.protect_from_cancel(() => router.machine.stop())
  ignore(router.until("^init: ready pid=1$"))
  ignore(router.until("^routing ready wan=eth1 lan=eth0$"))
  @network.relay(
    group,
    switch_port,
    port,
    clients.map(@network.client),
    check_lease~,
    client => {
      let link = @network.Link::new(
        client,
        b"\x52\x54\x00\x00\x02\x01",
        last~,
        reference=@lab.profile() == "dns",
        timeout=10000,
      )
      let ca = @lab.artifact("admin/server.crt")
      let pin = @lab.check_https(dir, port, ca, true)
      ignore(
        @process.run(
          "moon",
          ["-C", "tests/e2e/browser", "build", "routing/probe", "--deny-warn"],
          cwd=@lab.root,
          accepted_exit_code=c => c == 0,
        ),
      )
      @lab.run_browser(
        group,
        [
          "run", "routing", "--target", "js", "--deny-warn", "--", scenario, port,
          "170000",
        ],
        { "OPENLEPUS_PIN": pin },
        (path, cmd) => {
          assert_eq(path, "/routing")
          match cmd {
            "https" => @lab.check_https(dir, port, ca, false)
            "pending" => router.until("^settings pending$")
            "committed" => router.until("^settings committed$")
            _ => run(router, link, cmd)
          }
        },
      )
    },
  )
}
