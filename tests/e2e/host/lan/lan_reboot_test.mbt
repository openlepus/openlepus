///|
async fn wired_session(
  group : @async.TaskGroup,
  dir : String,
  scenario : String,
  run : async (@lab.Console, @network.Link, String) -> String,
) -> Unit {
  assert_eq(@lab.profile(), "native")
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
    [@network.client(1), @network.client(2)],
    client => {
      let link = @network.Link::new(
        client,
        b"\x52\x54\x00\x00\x02\x01",
        last=151,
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

///|
async test "native LAN restores confirmed reservations and lease DNS after reboot during a trial" {
  isolated(timeout=180000, (group, dir) => {
    let mut offline = None
    let fixed = b"\x0a\x2a\x00\x97"
    wired_session(group, dir, "lan-reboot", (router, link, cmd) => {
      match cmd {
        "bind" => {
          let ip = link.bind(2, "Desk", requested=fixed)
          assert_not_eq(ip, fixed)
          offline = Some(ip)
          "10.42.0." + ip[3].to_string()
        }
        "reboot" => {
          router.send("reboot")
          ""
        }
        "ready" => {
          ignore(router.until("^init: ready pid=1$"))
          router.until("^routing ready wan=eth1 lan=eth0$")
        }
        "verify" => {
          ignore(router.command("owner-status", radio=false))
          let dns = @string.parse_int(
            router.command("dns-status").split(" ").to_array()[0],
          )
          let dhcp = @string.parse_int(
            router.command("dhcp-status").split(" ").to_array()[0],
          )
          assert_true(dns > 1 && dhcp > 1 && dns != dhcp)
          assert_eq(link.bind(1, "Printer"), fixed)
          link.lookup(1, fixed, "desk", offline)
          link.lookup(1, fixed, "printer", Some(fixed))
          ""
        }
        _ => fail("unexpected reboot step " + cmd)
      }
    })
  })
}
