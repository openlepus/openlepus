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
          let desk = offline.unwrap()
          assert_eq(link.request(2, "Desk", 3, offline, unicast=true), desk)
          link.lookup(2, desk, "printer", Some(fixed))
          // A recovered DNS row alone cannot prove the new DHCP writer
          // still honors both the durable binding and the reservation.
          replace_worker(router, "dhcp")
          assert_eq(
            link.request(1, "Printer", 3, Some(fixed), unicast=true),
            fixed,
          )
          assert_eq(link.request(2, "Desk", 3, offline, unicast=true), desk)
          link.lookup(2, desk, "printer", Some(fixed))
          link.lookup(1, fixed, "desk", offline)
          assert_eq(
            router.command("dns-status").split(" ").to_array()[0].to_owned(),
            dns.to_string(),
          )
          ""
        }
        _ => fail("unexpected reboot step " + cmd)
      }
    })
  })
}
