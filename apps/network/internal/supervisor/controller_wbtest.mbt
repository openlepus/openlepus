///|
test "each fixture backs off independently and resets after ten seconds" {
  let mut delay = 0
  for expected in [2000, 4000, 8000, 8000] {
    delay = retry(delay, 0L)
    assert_eq(delay, expected)
  }
  assert_eq(retry(0, 0L), 2000)
  assert_eq(retry(delay, 9999L), 8000)
  assert_eq(retry(delay, 10000L), 2000)
}

///|
async test "a failed spawn and a child exit retry one role while its sibling keeps running" {
  for layout in [@roles.Separate, Family, Single] {
    assert_false(layout.direct_workers())
    let active = @async.Semaphore(1, initial_value=0)
    let backoff = @async.Semaphore(1, initial_value=0)
    let blocked = @async.Semaphore(1, initial_value=0)
    let started = []
    let delays = []
    let mut reaped = false
    let mut cancelled = false
    @async.with_timeout(2000, () => {
      @async.with_task_group(group => {
        group.spawn_bg(no_wait=true, () => {
          supervise(
            layout.spec(Dns),
            run_child=spec => {
              started.push(spec)
              defer {
                cancelled = true
              }
              active.release()
              blocked.acquire()
            },
            wait=_ => fail("running DNS cannot retry"),
          )
        })
        active.acquire()
        group.spawn_bg(no_wait=true, () => {
          supervise(
            layout.spec(Dhcp),
            run_child=spec => {
              started.push(spec)
              if started.length() == 2 {
                fail("spawn failed")
              }
              @async.pause()
              reaped = true
            },
            wait=delay => {
              delays.push(delay)
              if delays.length() == 2 {
                backoff.release()
                blocked.acquire()
              }
            },
          )
        })
        backoff.acquire()
        assert_true(reaped && !cancelled)
      })
    })
    assert_true(cancelled)
    assert_eq(delays, [2000, 4000])
    assert_eq(started, [layout.spec(Dns), layout.spec(Dhcp), layout.spec(Dhcp)])
  }
}
