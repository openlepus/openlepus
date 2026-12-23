///|
async test "native LAN restores confirmed reservations and lease DNS after reboot during a trial" {
  assert_eq(@lab.profile(), "native")
  @lab.isolated(timeout=180000, (group, dir) => {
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
