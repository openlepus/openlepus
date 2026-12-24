///|
test "manager announcements must use loopback and retain a requested port" {
  assert_eq(announced_port("Listening on http://127.0.0.1:4567/", 0), 4567)
  assert_true(
    (announced_port("http://127.0.0.1:4568/", 4567) catch { _ => -1 }) == -1,
  )
  assert_true(
    (announced_port("http://0.0.0.0:4567/", 0) catch { _ => -1 }) == -1,
  )
}

///|
async test "control commands are scoped to the suite and stop is idempotent" {
  @async.with_task_group(group => {
    let service = Supervisor::{
      group,
      root: "",
      suite: "dashboard",
      child: None,
      port: 0,
    }
    assert_eq(service.command("/stop"), "ok")
    assert_eq(service.command("/stop"), "ok")
    for path in ["/restart", "/start/en/module", "/posts", "/start/../manager"] {
      let result = Some(service.command(path)) catch { _ => None }
      assert_eq(result, None)
    }
  })
}

///|
async test "native fixture pipes preserve buffered lines and shut down on EOF" {
  @async.with_task_group(group => {
    let child = @process.spawn(
      group,
      "cat",
      [],
      stdin=FeedFromParent,
      stdout=Collect,
    )
    let service = Supervisor::{
      group,
      root: "",
      suite: "rescue-subscription",
      child: Some(child),
      port: 0,
    }
    child.stdin.write(b"one\ntwo\n")
    assert_eq(line(child), "one")
    assert_eq(line(child), "two")
    assert_eq(service.command("/posts"), "posts")
    service.stop()
    assert_eq(child.try_wait(), Some(0))
  })
}
