///|
test "update format rejects a different board, missing bytes and bad sizes" {
  let header = b"OLST\x00\x02\x00\x00\x00\x02\x00\x00"
  let content = Bytes::make(492, b'\x00') + b"MZ" + Bytes::make(1022, b'\x00')
  let good = header + b"virt-a64" + content
  assert_true(valid_package(good[:514], good.length()))
  assert_false(valid_package(b"", 0))
  assert_false(valid_package(good[:513], good.length()))
  assert_false(valid_package(good[:], 1535))
  assert_false(valid_package(good[:], good.length() + 1))
  assert_false(valid_package(header + b"virt-x64" + content, good.length()))
  assert_false(
    valid_package(b"OLST\xff\xff\xff\xff" + good[8:].to_owned(), good.length()),
  )
}

///|
async test "EFI staging separates a fragmented signature from the exact payload" {
  let dir = @fs.tmpdir(prefix="openlepus-staging")
  defer @fs.remove(dir, recursive=true)
  let path = dir + "/payload"
  let signature = Bytes::make(@rescue.SIGNATURE_BYTES, 0xa5)
  let body = Bytes::makei(@rescue.BLOCK_BYTES + 33, i => (i % 241).to_byte())
  let reader = @io.MemoryReader(w => {
    w.write(signature[:5])
    w.write(signature[5:].to_owned() + body[:9].to_owned())
    w.write(body[9:])
  })
  defer reader.close()
  assert_eq(stage_legacy(reader, path), Some((signature, body.length())))
  assert_eq(@fs.read_binary(path), body)
  for short in [b"", signature[:240].to_owned(), signature, signature + b"OLST"] {
    let bad = @io.MemoryReader(w => w.write(short))
    defer bad.close()
    assert_eq(stage_legacy(bad, path), None)
  }
}

///|
async test "durable progress is bounded even for the largest image" {
  let stages = []
  let total = @rescue.MAX_PACKAGE_BYTES
  let report = write_progress(total, stage => stages.push(stage))
  for i in 0..<=1000 {
    report((total.to_int64() * i.to_int64() / 1000L).to_int())
  }
  assert_eq(stages.length(), 21)
  for i, stage in stages {
    assert_eq(stage, Writing(percent=i * 5))
  }
}

///|
async test "buffered writes let an observer run before the next progress step" {
  @async.with_timeout(1000, () => {
    @async.with_task_group(group => {
      let ready = @async.Cond()
      let changed = @async.Cond()
      let mut current : @model.Maintenance = Idle
      let seen = []
      group.spawn_bg(no_wait=true) <| () => {
        ready.signal()
        while true {
          changed.wait()
          seen.push(current)
        }
      }
      ready.wait()
      let written = write_progress(100, next => {
        current = next
        changed.signal()
      })
      written(20)
      written(21)
      written(55)
      written(100)
      assert_eq(seen, [
        Writing(percent=20),
        Writing(percent=55),
        Writing(percent=100),
      ])
    })
  })
}

///|
/// Run only inside a private mount namespace with disposable /run.
async test "isolated firmware lease excludes a service restart owner" {
  if @env.get_env_var("OPENLEPUS_CONTROL_ISOLATED") != Some("1") {
    return
  }
  guard @roles.ChangeLease::acquire() is Acquired(restart_owner) else {
    fail("restart owner lease unavailable")
  }
  let called = Ref(false)
  assert_true(
    with_firmware_lease(() => {
      called.val = true
      Confirmed
    })
    is Busy,
  )
  assert_false(called.val)
  restart_owner.close()
  assert_true(
    with_firmware_lease(() => {
      called.val = true
      assert_true(@roles.ChangeLease::acquire() is Busy)
      Confirmed
    })
    is Confirmed,
  )
  assert_true(called.val)
  try with_firmware_lease(() => raise Failure("interrupted write")) catch {
    Failure("interrupted write") => ()
    err => raise err
  } noraise {
    _ => fail("write failure was suppressed")
  }
  let cancelled = @async.with_timeout_opt(50, () => {
    with_firmware_lease(() => {
      @async.sleep(5000)
      Confirmed
    })
  })
  assert_true(cancelled is None)
  guard @roles.ChangeLease::acquire() is Acquired(after) else {
    fail("firmware lease not released")
  }
  after.close()
}

///|
async test "reset intent replaces only an interrupted stage and refuses existing intent" {
  let root = @fs.tmpdir(prefix="openlepus-reset-intent")
  defer @fs.remove(root, recursive=true)
  @fs.write_text(root + "/reset.tmp", "y")
  stage_reset(root)
  assert_eq(@fs.read_text(root + "/reset"), "yes")
  assert_false(@fs.exists(root + "/reset.tmp"))
  @fs.write_text(root + "/reset", "other")
  assert_true((Some(stage_reset(root)) catch { _ => None }) is None)
  assert_eq(@fs.read_text(root + "/reset"), "other")
}
