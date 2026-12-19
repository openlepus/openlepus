///|
test "process snapshot handles unavailable memory and incomplete status" {
  let text = "Name:\tlepus\nState:\tS (sleeping)\nPid:\t82\nPPid:\t1\nVmRSS:\t2048 kB\n"
  let p = @diagnostics.parse_process(text).unwrap()
  assert_eq(p.pid, "82")
  assert_eq(p.parent, "1")
  assert_eq(p.state, "S")
  assert_eq(p.rss_kib, Some(2048UL))
  assert_true(@diagnostics.parse_process("Name: gone\n") is None)
  let p = @diagnostics.parse_process(
    "Name: kernel\nState: S\nPid: 2\nPPid: 0\n",
  ).unwrap()
  assert_true(p.rss_kib is None)
}

///|
test "role output only identifies canonical service roles" {
  assert_eq(
    @diagnostics.process_role(
      "/sbin/lepus", "/sbin/lepus\u0000dnsd\u0000secret",
    ),
    Some("dnsd"),
  )
  assert_true(
    @diagnostics.process_role("/bin/other", "other\u0000dnsd") is None,
  )
  assert_true(
    @diagnostics.process_role("/sbin/lepus", "lepus\u0000password") is None,
  )
}
