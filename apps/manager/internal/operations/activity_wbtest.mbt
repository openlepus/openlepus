///|
async test "an execution error keeps its own receipt and hides internal details" {
  let wired = activity(Wired)
  let system = activity(SystemConfirm)
  guard wired.operation is Some(_) &&
    system.operation is Some(_) &&
    wired.operation != system.operation else {
    fail("missing operation IDs")
  }
  let anonymous : Activity = { subject: Wireless, operation: None, last: None, }
  for
    (log, key) in [
      (wired, @ui.Message::SettingsFailed),
      (system, UpdateFailed),
      (anonymous, SettingsFailed),
    ] {
    let receipt = log.attempt(key, () => fail("private details"))
    assert_eq(receipt.operation, log.operation)
    assert_eq(receipt.decision, Failed(key))
    assert_eq(log.last, Some(Failed))
  }
}

///|
async test "cancellation propagates without a failure event" {
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      let log = activity(Wired)
      let started = @async.Semaphore(1, initial_value=0)
      let blocked = @async.Semaphore(1, initial_value=0)
      let task = group.spawn(() => {
        log.attempt(SettingsFailed, () => {
          started.release()
          blocked.acquire()
          Accepted(Saving)
        })
      })
      started.acquire()
      task.cancel()
      try task.wait() catch {
        @async.WaitedTaskAlreadyCancelled => ()
        err => raise err
      } noraise {
        _ => fail("cancellation swallowed")
      }
      assert_eq(log.last, Some(Checking))
    })
  })
}

///|
async test "accepting a change and confirming a boot slot record different facts" {
  let cases : Array[(@model.EventSubject, Decision, @model.EventKind)] = [
    (Wired, network_decision(Saving), Accepted),
    (Wireless, network_decision(WirelessApplying), Accepted),
    (Wired, network_decision(Expired), Rejected),
    (SystemConfirm, system_decision(Confirmed), Confirmed),
    (SystemConfirm, system_decision(Expired), Rejected),
    (Update, system_decision(Restarting), Restarting),
    (Reset, system_decision(Resetting), Restarting),
  ]
  for (subject, decision, event) in cases {
    let log = activity(subject)
    let receipt = log.attempt(UpdateFailed, () => decision)
    assert_eq(receipt.operation, log.operation)
    assert_eq(receipt.decision, decision)
    assert_eq(log.last, Some(event))
  }
  assert_eq(network_decision(Expired), Conflict(TrialExpired))
  assert_eq(system_decision(Expired), Conflict(UpdateExpired))
}
