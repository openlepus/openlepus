///|
async test "wired checks overlap, retain order and suspend together during a trial" {
  let last = @async.Semaphore(1, initial_value=0)
  let mut calls = 0
  let checks : Checks[Int32] = {
    kind: Wired,
    previous: None,
    resources: [
      (
        LanDhcpDns,
        @control.Reconciler(
          observe=_ => {
            calls += 1
            last.acquire()
            Ready
          },
          repair=_ => fail("healthy"),
        ),
      ),
      (
        ManagementProxy,
        @control.Reconciler(observe=_ => fail("unavailable"), repair=_ => {
          fail("unknown")
        }),
      ),
      (
        Forwarding,
        @control.Reconciler(
          observe=_ => {
            last.release()
            Ready
          },
          repair=_ => fail("healthy"),
        ),
      ),
    ],
  }
  @async.with_timeout(3000, () => {
    let first = checks.sample(Confirmed(1))
    assert_true(
      first
      is [
        { service: LanDhcpDns, condition: Ready, .. },
        { service: ManagementProxy, condition: Unknown, .. },
        { service: Forwarding, condition: Ready, .. },
      ],
    )
    assert_eq(checks.sample(Pending(2, saved=1, deadline=30, trial_id="one")), [])
    assert_eq(calls, 1)
    assert_eq(checks.sample(Confirmed(2)), first)
    assert_eq(calls, 2)
  })
}

///|
async test "radio repair waits for wireless DHCP readback" {
  let mut available = false
  let mut observed = false
  let mut associated = false
  let checks : Checks[Unit] = {
    kind: Wireless,
    previous: None,
    resources: [
      (
        WirelessDhcpDns,
        @control.Reconciler(
          observe=_ => {
            @async.pause()
            observed = available
            if available {
              Ready
            } else {
              Drifted
            }
          },
          repair=_ => available = true,
        ),
      ),
      (
        AccessPoint,
        @control.Reconciler(
          observe=_ => if associated { Ready } else { Drifted },
          repair=_ => associated = observed,
        ),
      ),
    ],
  }
  let results = checks.sample(Confirmed(()))
  assert_true(results.all(s => s.condition == Ready && s.repairs == 1UL))
}
