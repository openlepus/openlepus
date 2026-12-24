///|
async test "response delivery can follow already observed page state" {
  for code in [204, 503] {
    let ready = @async.Semaphore(1, initial_value=0)
    let mut status = 0
    let mut observed = false
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        ready.acquire()
        status = code
      })
      assert_eq(
        response_status(() => {
          if !observed {
            observed = true
            ready.release()
          }
          status
        }),
        code,
      )
    })
  }
}

///|
async test "an unexpected completed response is returned for the caller to reject" {
  assert_eq(response_status(() => 404), 404)
}

///|
async test "a missing response callback expires without accepting page readiness" {
  let timed_out = try {
    ignore(response_status(() => 0, timeout=30))
    false
  } catch {
    err => err is @async.TimeoutError
  }
  assert_true(timed_out)
}
