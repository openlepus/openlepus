///|
async test "activity follows real settings, rollback and LAN repair across manager restarts" {
  @lab.isolated(timeout=180000, (group, dir) => {
    let mut leases = 0
    let mut denied = false
    let mut offline = false
    wired_session(
      group,
      dir,
      "activity",
      radio=true,
      upstream=false,
      clients=[],
      on_line=line => {
        match line {
          "station DHCP ready" => leases += 1
          "station management denied" => denied = true
          "station probe failed" => offline = true
          _ => ()
        }
      },
      (router, _, cmd) => {
        guard cmd == "repair" else { fail("unexpected activity command") }
        ignore(router.until("^settings restored$", timeout=65000))
        // With no WAN peer the initial probe fails. The following
        // wired trials must leave the verified station connected.
        assert_true(denied && offline)
        assert_eq(leases, 1)
        async fn pid() {
          @string.parse_int(
            router.command("dns-status").split(" ").to_array()[0],
          )
        }
        let before = pid()
        ignore(router.command("stop-lan-dns"))
        for _ in 0..<30 {
          let current = pid()
          if current > 1 && current != before {
            return ""
          }
        }
        fail("LAN DNS worker was not replaced")
      },
    )
  })
}
