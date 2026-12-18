///|
test "NTP process identity accepts standalone and multicall commands" {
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
