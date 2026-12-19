///|
test "diagnostics do not claim service commands or marked WAN callbacks" {
  let args = ["/sbin/lepus", "status"]
  assert_true(select(args, _ => None) is Some(Status))
  for marker in ["OPENLEPUS_WAN_CLIENT_ID", "OPENLEPUS_WAN_INTERFACE"] {
    assert_true(
      select(args, key => if key == marker { Some("") } else { None }) is None,
    )
  }
  for
    name in [
      "manager", "network", "dnsd", "dhcpd", "ntpd", "httpd", "bound", "unknown",
    ] {
    assert_true(select(["/sbin/lepus", name], _ => None) is None)
  }
  assert_true(select(["/sbin/lepus", "free", "extra"], _ => None) is None)
}

///|
test "filesystem diagnostics accept bounded absolute paths" {
  assert_true(
    select(["lepus", "df", "/data"], _ => None) is Some(DiskSpace("/data")),
  )
  for path in ["relative", "/bad\u0000suffix", "/bad\npath"] {
    assert_true(select(["lepus", "df", path], _ => None) is None)
  }
  assert_true(select(["lepus", "df", "/data"], _ => Some("callback")) is None)
}

///|
async test "bounded procfs reads work despite zero reported file size" {
  let text = proc_text("/proc/self/status")
  let snapshot = parse_process(text).unwrap()
  assert_true(!snapshot.pid.is_empty())
  assert_true(!snapshot.parent.is_empty())
  let out : FixedArray[UInt64] = [0UL, 0UL, 0UL]
  assert_eq(space(b"/\x00", out), 0)
  assert_true(out[2] <= out[1] && out[1] <= out[0])
  assert_true(space(b"/openlepus-missing-diagnostic-path\x00", out) != 0)
}

///|
test "terminal tables escape control characters and use a shared missing value" {
  assert_eq(
    table_row(["name", "line\nnext", "tab\tcell", "\u001b[2J"]),
    "name\tline?next\ttab?cell\t?[2J",
  )
  assert_eq(optional_cell(None), "-")
  assert_eq(optional_cell(Some("ready")), "ready")
}

///|
test "network views are read-only and reject extra parameters" {
  for kind in ["link", "addr", "route", "neigh"] {
    assert_true(select(["lepus", "ip", kind], _ => None) is Some(Network(_)))
    assert_true(select(["lepus", "ip", kind, "delete"], _ => None) is None)
    assert_true(select(["lepus", "ip", kind], _ => Some("callback")) is None)
  }
  assert_true(select(["lepus", "ip", "write"], _ => None) is None)
  assert_eq(safe(Some("bad\u001bname")), "bad?name")
}
