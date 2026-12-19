///|
test "bounded editing preserves cursor, history and cancellation" {
  let e = Editor::new()
  for byte in b"ac" {
    e.input(byte) |> ignore
  }
  for byte in b"\x1b[D" {
    e.input(byte) |> ignore
  }
  e.input(b'b') |> ignore
  assert_eq(e.line, "abc")
  assert_true(e.input(b'\n') is Submit("abc"))
  for byte in b"\x1b[A" {
    e.input(byte) |> ignore
  }
  assert_eq(e.line, "abc")
  assert_true(e.input(b'\x03') is Cancel)
  assert_eq(e.line, "")
  assert_true(e.input(b'\x04') is Exit)
  for _ in 0..<1100 {
    e.input(b'a') |> ignore
  }
  assert_eq(e.line.length(), 1024)
  assert_true(e.input(b'\n') is Rejected)
  e.input(b'\x1b') |> ignore
  assert_true(e.input(b'\x03') is Cancel)
}

///|
test "completion and history remain session-local" {
  let e = Editor::new()
  for byte in b"upt\t" {
    e.input(byte) |> ignore
  }
  assert_eq(e.line, "uptime ")
  assert_true(e.input(b'\n') is Submit("uptime"))
  assert_eq(Editor::new().history.length(), 0)
  let socket = Editor::new()
  for byte in b"ss\t" {
    socket.input(byte) |> ignore
  }
  assert_eq(socket.line, "ss ")
  let dns = Editor::new()
  for byte in b"nsl\t" {
    dns.input(byte) |> ignore
  }
  assert_eq(dns.line, "nslookup ")
  assert_true(requested(["/bin/lsh"], _ => None))
  assert_true(requested(["-lsh"], _ => None))
  assert_true(requested(["/bin/lsh", "--invalid"], _ => None))
  assert_false(requested(["/sbin/dhcpd", "shell"], _ => None))
  assert_false(requested(["/bin/lepus-shell"], _ => None))
  assert_false(requested(["/bin/lsh"], _ => Some("callback")))
  assert_true(requested(["/sbin/lepus", "shell"], _ => None))
  assert_true(!requested(["/sbin/lepus"], _ => None))
  assert_true(!requested(["lepus", "shell"], _ => Some("callback")))
}

///|
async test "shell catalog dispatches only registered diagnostic commands" {
  assert_eq(@commands.dispatch("uptime", [], (_, _) => false), Some(0))
  assert_eq(
    @commands.dispatch("cat", ["/etc/shadow"], (_, _) => false),
    Some(2),
  )
  assert_eq(@commands.dispatch("dhcpd", [], (_, _) => true), None)
}

///|
async test "shell command rejects arguments without opening a session" {
  assert_eq(command(["--invalid"]), 2)
}

///|
test "login context accepts only public observation variables" {
  assert_eq(parse_context("OPENLEPUS_ROLE=router\n").length(), 1)
  for
    text in [
      "PATH=/tmp\n", "OPENLEPUS_ROLE=router\nOPENLEPUS_ROLE=other\n", "OPENLEPUS_WAN=wan\u0000bad\n",
    ] {
    let rejected = try {
      parse_context(text) |> ignore
      false
    } catch {
      _ => true
    }
    assert_true(rejected)
  }
}

///|
test "transitional login handoff accepts only the getty entry" {
  assert_true(login_requested(["/bin/lepus-login", "--"], _ => None))
  assert_false(login_requested(["/bin/lepus-login", "--", "root"], _ => None))
  assert_false(login_requested(["/sbin/lepus", "--"], _ => None))
  assert_false(
    login_requested(["/bin/lepus-login", "--"], _ => Some("callback")),
  )
}
