///|
extern "C" fn test_pid() -> Int32 = "getpid"

///|
async test "typed process observations include the current process" {
  let observations = @diagnostics.collect_processes()
  assert_true(
    observations
    .iter()
    .any(item => {
      item.process.pid == test_pid().to_string() &&
      !item.process.parent.is_empty() &&
      !item.process.state.is_empty() &&
      !item.process.name.is_empty()
    }),
  )
}

///|
test "typed filesystem observations validate paths and report capacity" {
  let root = @diagnostics.filesystem_space("/")
  assert_true(root.available_bytes <= root.free_bytes)
  assert_true(root.free_bytes <= root.total_bytes)
  for path in ["relative", "/invalid\u0000path", "/openlepus-missing-path"] {
    assert_true(
      try {
        @diagnostics.filesystem_space(path) |> ignore
        false
      } catch {
        _ => true
      },
    )
  }
}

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
    @diagnostics.process_role("/sbin/network", "/sbin/network\u0000"),
    Some("network"),
  )
  assert_eq(
    @diagnostics.process_role("/sbin/network", "/sbin/network\u0000bound\u0000"),
    None,
  )
  assert_eq(
    @diagnostics.process_role(
      "/sbin/dhcpd", "/sbin/dhcpd\u0000--pid-file=/run/dhcp.pid\u0000",
    ),
    Some("dhcpd"),
  )
  assert_eq(@diagnostics.process_role("/sbin/dhcpd", "/sbin/dnsd\u0000"), None)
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
