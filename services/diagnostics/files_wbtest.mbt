///|
test "file commands exclude credentials, traversal and arbitrary sources" {
  assert_true(
    select(["lepus", "service", "status"], _ => None) is Some(ServiceStatus),
  )
  assert_true(
    select(["lepus", "ls", "/proc"], _ => None) is Some(Files("ls", "/proc")),
  )
  assert_true(
    select(["lepus", "cat", "/proc/uptime"], _ => None)
    is Some(Files("cat", "/proc/uptime")),
  )
  for
    path in [
      "/etc/shadow", "/data/settings", "/proc/self/environ", "/proc/../etc/shadow",
      "/proc/uptime/",
    ] {
    assert_true(!diagnostic_path(path))
    assert_true(select(["lepus", "cat", path], _ => None) is None)
  }
  assert_eq(last_lines("a\nb\nc\n", 2), "b\nc")
  assert_eq(last_lines("a\nb\nc", 2), "b\nc")
  assert_eq(last_lines("", 20), "")
  assert_eq(last_lines("a\n", 0), "")
}

///|
async test "native read rejects symlink leaf and parent escapes" {
  let root = @fs.tmpdir(prefix="diagnostic-files")
  defer @fs.remove(root, recursive=true)
  @fs.write_text(root + "/source", "known text")
  @fs.symlink(target=root + "/source", root + "/link")
  @fs.symlink(target=root, root + "/parent")
  let out = Bytes::make(64, 0)
  for path in [root + "/link", root + "/parent/source", root + "/absent"] {
    assert_true(read_file(@utf8.encode(path + "\u0000"), out, out.length()) < 0)
  }
  assert_eq(
    read_file(@utf8.encode(root + "/source\u0000"), out, out.length()),
    10,
  )
  assert_eq(@utf8.decode(out[:10]), "known text")
  assert_true(read_file(@utf8.encode(root + "\u0000"), out, out.length()) < 0)
}

///|
test "service observations obey dashboard freshness boundaries" {
  let sample : @model.ServiceStatus = {
    service: Forwarding,
    condition: Ready,
    at: Some(10UL),
    repairs: 0UL,
  }
  assert_eq(health_condition(sample, 9UL), "unknown")
  assert_eq(health_condition({ ..sample, at: None, }, 10UL), "unknown")
  assert_eq(
    health_condition(sample, 10UL + @ui.service_lifetime(Forwarding)),
    "stale",
  )
}
