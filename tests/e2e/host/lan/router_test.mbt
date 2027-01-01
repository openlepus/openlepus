///|
async fn router_args(
  dir : String,
  extra : String,
  reuse~ : Bool = false,
  seeded~ : Bool = false,
) -> Array[String] {
  let cpus = @lab.router_cpus()
  let quick = @env.get_env_var("OPENLEPUS_TEST_MODE") == Some("quick")
  let args = @lab.router_guest(
    dir,
    "OPENLEPUS_ROLE=router OPENLEPUS_STATION=verify " +
    extra +
    (if quick { " OPENLEPUS_TRIAL=quick" } else { "" }),
    admin=true,
  )
  args.append(["-smp", cpus])
  @lab.state_disk(args, dir, reuse~, seeded~)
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
  radio~ : Bool = false,
  upstream~ : Bool = true,
  seeded~ : Bool = false,
  bridge~ : Bool = false,
  on_line~ : (String) -> Unit = _ => (),
  browser_timeout~ : Int32 = 170000,
  run : async (@lab.Console, @network.Link, String) -> String,
) -> Unit {
  let switch_listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer switch_listener.close()
  let switch_port = switch_listener.local_addr().port.to_string()
  let finish = @lab.timer("lan/" + scenario)
  defer finish()
  let args = router_args(
    dir,
    if bridge {
      "OPENLEPUS_LAN_BRIDGE=1"
    } else if radio {
      ""
    } else {
      "mac80211_hwsim.radios=0"
    },
    seeded~,
  )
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
    "server=off,addr.type=inet,addr.host=127.0.0.1,addr.port=" + switch_port,
  )
  let router = @lab.console(group, args, on_line~)
  defer @async.protect_from_cancel(() => router.machine.stop())
  ignore(router.until("^init: ready pid=1$"))
  ignore(router.until("^routing ready wan=eth1 lan=eth0$"))
  let guests : Map[String, @lab.Console] = { "router": router }
  defer @async.protect_from_cancel(() => {
    if guests.get("upstream") is Some(vm) {
      vm.machine.stop()
    }
  })
  if radio {
    let quick = @env.get_env_var("OPENLEPUS_TEST_MODE") == Some("quick")
    assert_eq(
      router.until("^trial windows wired="),
      if quick {
        "trial windows wired=15 wireless=6"
      } else {
        "trial windows wired=30 wireless=30"
      },
    )
    if upstream {
      let upstream = @lab.qemu(
        @lab.artifact("lab.sqfs"),
        "OPENLEPUS_ROLE=upstream OPENLEPUS_STATION=verify",
      )
      @lab.link(
        upstream,
        "wan",
        "01:02",
        "server=off,addr.type=unix,addr.path=" + dir + "/wan",
      )
      guests["upstream"] = @lab.console(group, upstream)
    }
  }
  @network.relay(
    group,
    switch_listener,
    clients.map(@network.client),
    check_lease~,
    (client, relay, port) => {
      guests["client"] = relay
      let link = @network.Link::new(
        client,
        b"\x52\x54\x00\x00\x02\x01",
        last~,
        reference=!(@lab.profile() is ("dhcp" | "native")),
        timeout=10000,
      )
      let ca = @lab.artifact("admin/server.crt")
      let pin = @lab.check_https(dir, port, ca, true)
      @lab.build_probe()
      @lab.run_browser(
        group,
        [
          "run",
          "routing",
          "--target",
          "js",
          "--deny-warn",
          "--",
          scenario,
          port,
          browser_timeout.to_string(),
        ],
        { "OPENLEPUS_PIN": pin },
        (path, cmd) => {
          assert_eq(path, "/routing")
          if cmd.split("\n").map(x => x.to_owned()).to_array()
            is [role, op, .. rest] &&
            guests.get(role) is Some(vm) {
            return vm.dispatch(op, rest)
          }
          match cmd {
            "stop-relay" => {
              relay.machine.stop()
              ""
            }
            "profile" => @lab.profile()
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

///|
async fn four_slots(dir : String) -> Unit {
  @fs.mkdir(dir + "/seed")
  @fs.write_text(
    dir + "/seed/settings",
    (
      #|{"wan_mode":"Static","wan":"192.0.2.2","wan_prefix":24,"gateway":"192.0.2.1","resolver":"192.0.2.1","lan":"10.42.0.1","lan_prefix":24,"first":"10.42.0.100","last":"10.42.0.103","allow_http":true}
    ),
  )
}

///|
fn management_wan(args : Array[String], wan : String) -> Unit {
  @lab.link(
    args,
    "wan",
    "11:01",
    "server=on,addr.type=inet,addr.host=127.0.0.1,addr.port=" + wan,
  )
}

///|
/// Keep the DHCP pool untouched when only a management connection is needed.
#callsite(autofill(loc))
async fn https_lan(
  group : @async.TaskGroup,
  args : Array[String],
  on_line~ : (String) -> Unit = _ => (),
  loc~ : SourceLoc,
) -> (@lab.Console, String) {
  args.append([
    "-netdev", "user,id=lan,restrict=on,net=10.42.0.0/24,hostfwd=tcp:127.0.0.1:0-10.42.0.1:443",
    "-device", "virtio-net-device,netdev=lan,mac=52:54:00:00:12:01",
  ])
  @lab.console_with_forward(
    group,
    args,
    backend="lan",
    guest=443,
    on_line~,
    loc~,
  )
}
