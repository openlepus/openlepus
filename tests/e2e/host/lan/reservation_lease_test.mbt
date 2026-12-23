///|
async test "wired reservations respect active leases during rollback and reboot" {
  @lab.isolated(timeout=420000, (group, dir) => {
    wired_session(
      group,
      dir,
      "reservation-lease",
      clients=[1, 2, 3],
      last=150,
      check_lease=true,
      browser_timeout=410000,
      (vm, link, cmd) => {
        guard cmd == "borrow" else { fail("unexpected reservation command") }
        let fixed = b"\x0a\x2a\x00\x96"
        let start = @async.now()
        assert_eq(link.bind(2, "", requested=fixed, seconds=120), fixed)
        ignore(vm.until("^settings restored$", timeout=65000))
        // The restored reservation cannot steal an unexpired trial lease.
        ignore(link.request(1, "", 1, None, silent=true))
        // No option 51. The ACK must remain within the original grant.
        assert_eq(
          link.request(
            2,
            "",
            3,
            Some(fixed),
            unicast=true,
            original=(120, start),
          ),
          fixed,
        )
        ignore(link.request(2, "", 7, Some(fixed), selected=true, unicast=true))
        assert_not_eq(link.bind(3, "", requested=fixed), fixed)
        assert_eq(link.bind(1, ""), fixed)
        ""
      },
    )
  })
}
