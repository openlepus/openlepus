///|
test "NTP process identity accepts standalone and multicall commands" {
  assert_true(
    ntp_command(
      "/sbin/ntpd",
      "/sbin/ntpd",
      "/sbin/ntpd\u0000--pid-file=/run/ntp.pid\u000010.42.0.1\u0000-\u0000",
      shared=false,
    ),
  )
  assert_true(
    ntp_command(
      "/sbin/lepus",
      "/sbin/lepus",
      "/sbin/lepus\u0000ntpd\u0000--pid-file=/run/ntp.pid\u000010.42.0.1\u0000-\u0000",
      shared=true,
    ),
  )
  assert_true(
    ntp_command(
      "/usr/sbin/lepus-ntpd",
      "/usr/sbin/lepus-ntpd",
      "/usr/sbin/lepus-ntpd\u0000--pid-file=/run/ntp.pid\u000010.42.0.1\u0000-\u0000",
      shared=false,
    ),
  )
  assert_false(
    ntp_command(
      "/sbin/lepus",
      "/sbin/lepus",
      "/sbin/lepus\u0000network\u0000",
      shared=true,
    ),
  )
  assert_false(ntp_command("/sbin/lepus", "/sbin/lepus", "", shared=true))
}

///|
async test "a clock worker returning the wrong identity loses only its own channel" {
  @async.with_task_group(group => {
    let ports = wired_ports(Some("eth1"), Some("eth0"), profile=Some("native"))
    let child = @process.spawn(
      group,
      "/bin/sh",
      ["-c", "head -c 8 /dev/zero; exec cat"],
      stdin=FeedFromParent,
      stdout=Collect,
      no_wait=true,
      cancel_handler=@process.hard_cancel(),
    )
    ports.ntp.started(child)
    ports.services.dns.start()
    let dns = test_channel(group, ports.services)
    defer @async.protect_from_cancel(() => dns.stop())
    ports.services.channel = Some(dns)
    ports.set_ntp(Some(["192.0.2.123"]))
    assert_true(ports.ntp.process is None)
    assert_eq(ports.time_revision, 0UL)
    assert_eq(ports.time_sources, ["192.0.2.123"])
    assert_true(ports.services.current(dns))
    assert_true(dns.owner.child().try_wait() is None)
    ignore(@async.with_timeout(2000, () => child.wait()))
  })
}
