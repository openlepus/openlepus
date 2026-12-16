///|
async test "direct workers publish once at readiness and advance only the DHCP generation" {
  let root = @fs.tmpdir(prefix="openlepus-intent")
  defer @fs.remove(root, recursive=true)
  let path = root + "/sm-action"
  let actions : Array[@roles.Intent] = []
  let workers = Fixtures::new(path, intent => {
    actions.push(intent)
    true
  })
  @fs.write_text(path, "change-dhcp\n")
  @fs.write_text(path + ".tmp", "enable-dhcp\n")
  workers.clear()
  assert_false(@fs.exists(path))
  assert_false(@fs.exists(path + ".tmp"))
  workers.poll()
  assert_eq(actions, [])
  workers.enable()
  let initial : @roles.Intent = {
    role: Dhcp,
    subnet: Lan,
    generation: 1L,
    enabled: true,
  }
  assert_eq(actions, [initial, { ..initial, role: Dns, }])
  try workers.enable() catch {
    _ => ()
  } noraise {
    _ => fail("duplicate activation accepted")
  }
  let mut sent = 2
  for
    (token, generation, enabled) in [
      ("disable-dhcp", 2L, false),
      ("stale-dhcp", 1L, true),
      ("enable-dhcp", 3L, true),
      ("change-dhcp", 4L, true),
      ("disable-dhcp", 5L, false),
      ("stale-dhcp", 4L, true),
      ("enable-dhcp", 6L, true),
    ] {
    @fs.write_text(path + ".tmp", token + "\n", permission=0o600)
    @fs.rename(path + ".tmp", path)
    workers.poll()
    assert_false(@fs.exists(path))
    assert_eq(actions[sent], { ..initial, generation, enabled, })
    sent += 1
    workers.poll()
    assert_eq(actions.length(), sent)
  }
}

///|
async test "the action file cannot select other roles, commands, or generation numbers" {
  let root = @fs.tmpdir(prefix="openlepus-action")
  defer @fs.remove(root, recursive=true)
  let path = root + "/sm-action"
  let actions = []
  let workers = Fixtures::new(path, intent => {
    actions.push(intent)
    true
  })
  workers.enable()
  for
    invalid in [
      b"",
      b"disable-dhcp",
      b"disable-dns\n",
      b"stale-dhcp\n",
      b"change-dhcp\r\n",
      b"enable-dhcp\x00\n",
      b"dhcp 99\n",
      b"disable-dhcp\nenable-dhcp\n",
      Bytes::make(4096, 0xff),
    ] {
    @fs.write_binary(path, invalid[:])
    workers.poll()
    assert_false(@fs.exists(path))
  }
  let other = root + "/other"
  @fs.write_text(other, "disable-dhcp\n")
  @fs.symlink(target=other, path)
  workers.poll()
  assert_false(@fs.exists(path))
  assert_eq(@fs.read_text(other), "disable-dhcp\n")
  assert_eq(actions.length(), 2)
  assert_eq(workers.dhcp_generation, 1L)
}

///|
async test "the controller propagates a failed initial or replacement publication" {
  let root = @fs.tmpdir(prefix="openlepus-publish")
  defer @fs.remove(root, recursive=true)
  let path = root + "/sm-action"
  for failed in [@roles.Dhcp, Dns] {
    let workers = Fixtures::new(path, intent => intent.role != failed)
    try workers.enable() catch {
      _ => ()
    } noraise {
      _ => fail("partial activation succeeded")
    }
  }
  let workers = Fixtures::new(path, intent => intent.generation == 1L)
  workers.enable()
  @fs.write_text(path, "change-dhcp\n")
  try workers.poll() catch {
    _ => ()
  } noraise {
    _ => fail("replacement ignored a failed send")
  }
  assert_false(@fs.exists(path))
  assert_eq(workers.dhcp_generation, 1L)
}
