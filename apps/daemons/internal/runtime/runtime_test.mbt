///|
test "a service port accepts only a canonical unicast IPv4 address" {
  assert_eq(@runtime.endpoint("192.0.2.1", 53).to_string(), "192.0.2.1:53")
  for
    invalid in [
      "", "0.1.2.3", "127.0.0.1", "224.0.0.1", "255.255.255.255", "::1", "192.0.02.1",
      "192.0.2.1:443", "example.test",
    ] {
    try @runtime.endpoint(invalid, 443) catch {
      _ => ()
    } noraise {
      _ => fail("unexpected endpoint")
    }
  }
}

///|
async test "PID publication replaces the old inode and an interrupted stage" {
  let root = @fs.tmpdir(prefix="daemon-pid")
  defer @fs.remove(root, recursive=true)
  let pid = @linux.process_id().to_string()
  for (suffix, newline) in [(".tmp", false), (".new", true)] {
    let path = root + "/worker.pid"
    @fs.write_text(path, "42")
    @fs.write_text(path + suffix, "interrupted")
    let old = @fs.open(path, mode=ReadOnly)
    defer old.close()
    @runtime.publish_pid(path, suffix~, newline~)
    assert_eq(old.read_all(), b"42")
    assert_eq(@fs.read_text(path), if newline { pid + "\n" } else { pid })
    assert_false(@fs.exists(path + suffix))
  }
}

///|
async test "a failed staging write preserves the published PID" {
  let root = @fs.tmpdir(prefix="daemon-pid")
  defer @fs.remove(root, recursive=true)
  let path = root + "/worker.pid"
  @fs.write_text(path, "42")
  @fs.mkdir(path + ".tmp")
  try @runtime.publish_pid(path) catch {
    _ => ()
  } noraise {
    _ => fail("unexpected PID replacement")
  }
  assert_eq(@fs.read_text(path), "42")
}
