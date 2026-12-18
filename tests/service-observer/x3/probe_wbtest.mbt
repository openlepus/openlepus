///|
test "wired TXT accepts only the expected ID, flags and single compressed record" {
  let id = b"\xab\xcd"
  let body = b"\x00\x01\x00\x01\x00\x00\x00\x00" + question + answer
  let packet = id + b"\x84\x00" + body
  assert_true(valid_txt(id, packet))
  assert_true(valid_txt(id, id + b"\x84\x80" + body))
  assert_false(valid_txt(b"\xcd\xab", packet))
  assert_false(valid_txt(id, id + b"\x84\x03" + body))
  assert_false(valid_txt(id, packet + b"\x00"))
  assert_false(valid_txt(id, packet[:packet.length() - 1].to_owned() + b"x"))
}

///|
test "inotify dispatch distinguishes moves, opens and unrelated files" {
  assert_true(event(0x80, b"trial\x00\x00") is Inbox("trial", "submit"))
  assert_true(event(0x20, b"confirm\x00") is Inbox("confirm", "open"))
  assert_true(event(0x80, b"active\x00") is Active)
  assert_true(event(0x20, b"active\x00") is Skip)
  assert_true(event(0x80, b"trial.tmp\x00") is Skip)
}

///|
test "the first CPU row excludes guest time and preserves idle and iowait" {
  let buf = "cpu  1 2 3 4 5 6 7 8 9 10\ncpu0 1 2 3 4 5 6 7 8 9 10\nprocesses 42\n"
  assert_eq(cpu(buf), Some((27L, 4L, 5L)))
  assert_eq(@proc.field(buf, "processes "), 42L)
  assert_true(cpu("cpu  1 2 3 4 5 6 7\n") is None)
  assert_true(cpu("cpu  1 2 3 4 5 6 7 a\n") is None)
}

///|
test "native commands require exact roles and pool while references can split" {
  let dhcp = b"/usr/sbin/lepus-dhcpd\x00--pid-file=/run/dhcp.pid\x00eth0\x0010.42.0.1\x00255.255.255.0\x0010.42.0.100\x0010.42.0."
  let dns = b"/usr/sbin/lepus-dnsd\x00--pid-file=/run/dns.pid\x00eth0\x0010.42.0.1\x00board\x00192.0.2.1\x00eth1\x00"
  let range = b"/usr/sbin/dnsmasq\x00--dhcp-range=10.42.0.100,10.42.0.150,255.255.255.0,1h\x00"
  assert_eq(roles("/usr/sbin/lepus-dhcpd", dhcp + b"160\x00"), Some((1, 160)))
  assert_true(roles("/usr/sbin/lepus-dhcpd", dhcp + b"170\x00") is None)
  assert_eq(roles("/usr/sbin/lepus-dnsd", dns), Some((2, 0)))
  assert_true(roles("/usr/sbin/lepus-dnsd", dns + b"extra\x00") is None)
  assert_eq(roles("/usr/sbin/dnsmasq", range + b"--port=0\x00"), Some((5, 150)))
  assert_eq(
    roles(
      "/usr/sbin/dnsmasq",
      range + b"--txt-record=ready.openlepus.test,wired\x00",
    ),
    Some((3, 150)),
  )
}

///|
test "standalone management and HTTPS use distinct commands on the same ELF" {
  let manager = b"/router\x00"
  let https = manager + b"httpd\x0010.42.0.1\x00"
  assert_eq(roles("/router", manager), Some((0, 0)))
  assert_eq(roles("/router", https), Some((8, 0)))
  assert_eq(roles("/router", manager + b"manager\x00"), None)
  assert_eq(roles("/router", manager + b"httpd\x000.0.0.0\x00"), None)
  assert_eq(roles("/router", https + b"extra\x00"), None)
}
