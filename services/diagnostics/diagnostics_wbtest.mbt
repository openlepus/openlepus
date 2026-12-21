///|
test "diagnostics do not claim service commands or marked WAN callbacks" {
  let args = ["/sbin/lepus", "status"]
  assert_true(select(args, _ => None) is Some(Status))
  assert_true(
    select(["lepus", "status", "media"], _ => None) is Some(MediaStatus),
  )
  assert_true(
    select(["lepus", "status", "media", "/dev/vdb"], _ => None) is None,
  )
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
  let text = @processes.read_text("/proc/self/status")
  let root = @fs.tmpdir(prefix="diagnostic-bound")
  defer @fs.remove(root, recursive=true)
  let path = root + "/input"
  @fs.write_text(path, "1234")
  assert_eq(@processes.read_text(path, limit=4), "1234")
  assert_true(
    try {
      @processes.read_text(path, limit=3) |> ignore
      false
    } catch {
      _ => true
    },
  )
  let snapshot = parse_process(text).unwrap()
  assert_true(!snapshot.pid.is_empty())
  assert_true(!snapshot.parent.is_empty())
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

///|
test "ping accepts one numeric address and never claims WAN callbacks" {
  assert_true(
    select(["lepus", "ping", "127.0.0.1"], _ => None) is Some(Ping(_)),
  )
  for
    args in [
      ["lepus", "ping", "example.com"],
      ["lepus", "ping", "127.0.0.1", "extra"],
      ["lepus", "ping", "127.0.0.1\u0000"],
    ] {
    assert_true(select(args, _ => None) is None)
  }
  assert_true(
    select(["lepus", "ping", "127.0.0.1"], _ => Some("callback")) is None,
  )
}

///|
async test "a missing reply stays distinct from a probe failure" {
  let missing = try {
    ping_with("192.0.2.1", _ => @icmp.NoReply)
    false
  } catch {
    NoReply(target) => target == "192.0.2.1"
    _ => false
  }
  assert_true(missing)
  let failed = try {
    ping_with("192.0.2.1", _ => fail("socket failed"))
    false
  } catch {
    NoReply(_) => false
    _ => true
  }
  assert_true(failed)
}

///|
test "DNS diagnostics admit bounded names and an optional numeric resolver" {
  assert_true(
    select(["lepus", "nslookup", "example.com"], _ => None)
    is Some(Nslookup(_, None)),
  )
  assert_true(
    select(["lepus", "nslookup", "example.com", "192.0.2.1"], _ => None)
    is Some(Nslookup(_, Some(_))),
  )
  assert_true(
    select(["lepus", "nslookup", "example.com", "dns.example"], _ => None)
    is None,
  )
  assert_true(
    select(["lepus", "nslookup", "a", "1.1.1.1", "extra"], _ => None) is None,
  )
  assert_true(select(["lepus", "nslookup", "a"], _ => Some("callback")) is None)
  assert_eq(dns_name(b"\x03a\x1bb\x00"), "a?b")
}

///|
async test "DNS command performs A and AAAA against the selected resolver" {
  @async.with_timeout(3000, () => {
    let server = @socket.UdpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer server.close()
    @async.with_task_group(group => {
      let task = group.spawn(() => {
        nslookup_at("example.com", "127.0.0.1", server.local_addr().to_string())
      })
      for kind in [1, 28] {
        let (question, peer) = server.recv()
        assert_eq(question[question.length() - 3].to_int(), kind)
        let reply = question[:2].to_owned() +
          b"\x81\x80" +
          question[4:].to_owned()
        server.send(reply, peer)
      }
      task.wait()
    })
  })
}

///|
test "network commands share IPv4 argument admission" {
  for value in ["", "dns.example", "1.2.3.4\u0000", "1234567890123456"] {
    assert_true(select(["lepus", "ping", value], _ => None) is None)
    assert_true(
      select(["lepus", "nslookup", "example.com", value], _ => None) is None,
    )
  }
  for value in ["127.0.0.1", "192.0.2.1", "999.1.1.1"] {
    assert_true(select(["lepus", "ping", value], _ => None) is Some(Ping(_)))
    assert_true(
      select(["lepus", "nslookup", "example.com", value], _ => None)
      is Some(Nslookup(_, Some(_))),
    )
  }
}

///|
async test "host cannot select a disk or request the installation scan" {
  assert_eq(status_command(["media"]), 1)
  assert_eq(status_command(["media", "/dev/vda"]), 2)
  assert_eq(status_command(["media", "--full"]), 2)
}

///|
test "version distinguishes the installed label from missing release metadata" {
  assert_eq(release_text(Some("0.0.1")), "OpenLepus 0.0.1")
  assert_eq(release_text(Some("test-2")), "OpenLepus test-2")
  assert_eq(release_text(None), "OpenLepus (release unavailable)")
}
