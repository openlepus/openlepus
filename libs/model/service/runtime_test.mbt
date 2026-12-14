///|
fn runtime() -> @service.Runtime[Int32, String] {
  @service.Runtime::new(10, accepts=n => n > 0).unwrap()
}

///|
test "configuration trials are atomic and only the current owner can settle" {
  let invalid : @service.Runtime[Int32, String]? = @service.Runtime::new(0, accepts=n => {
    n > 0
  })
  assert_true(invalid is None)
  let r = runtime()
  assert_eq(r.apply(2), None)
  r.start()
  let first = r.snapshot()
  r.start()
  assert_eq(r.apply(-1), None)
  assert_eq(r.snapshot(), first)
  let a = r.apply(20).unwrap()
  assert_eq(r.config(), 20)
  assert_eq(r.apply(30), None)
  assert_false(r.publish(first.epoch, Some("old")))
  assert_true(r.rollback(a))
  assert_eq(r.config(), 10)
  assert_false(r.publish(a, Some("discard")))
  let b = r.apply(30).unwrap()
  assert_false(r.confirm(a))
  assert_false(r.rollback(a))
  assert_true(r.publish(b, Some("new")))
  assert_true(r.confirm(b))
  assert_false(r.rollback(b))
  assert_eq(r.snapshot().value, Some("new"))
  ignore(r.apply(40))
  r.stop()
  let stopped = r.snapshot()
  r.stop()
  assert_eq(r.snapshot(), stopped)
  assert_false(r.publish(stopped.epoch, None))
  r.start()
  assert_eq(r.config(), 30)
  assert_false(r.snapshot().trial)
  assert_eq(r.snapshot().value, None)
}

///|
test "slow readers resync to one snapshot and failures survive confirmation" {
  let r = runtime()
  r.start()
  let token = r.apply(25).unwrap()
  let before = r.snapshot()
  assert_eq(r.since(before.revision), None)
  for _ in 0..<1000 {
    assert_true(r.publish(token, Some("sample")))
  }
  let last = r.since(before.revision).unwrap()
  assert_eq(last.revision, before.revision + 1000UL)
  assert_eq(last.metrics.published, 1000UL)
  assert_eq(last.event, Published)
  assert_true(r.publish(token, None))
  assert_eq(r.snapshot().event, Failed)
  assert_eq(r.snapshot().value, None)
  assert_true(r.confirm(token))
  assert_true(r.snapshot().failed)
  assert_true(r.publish(token, Some("fresh")))
  assert_eq(r.snapshot().event, Recovered)
  assert_eq(r.snapshot().metrics.failures, 1UL)
  assert_false(r.snapshot().failed)
  r.stop()
  r.start()
  assert_false(r.publish(token, None))
  assert_eq(r.snapshot().metrics.failures, 1UL)
}
