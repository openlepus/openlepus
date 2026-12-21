///|
async test "process endpoint preserves typed observations and unavailable errors" {
  let row : @model.ProcessObservation = {
    process: {
      pid: "7",
      parent: "1",
      state: "S",
      name: "dnsd",
      rss_kib: Some(12UL),
    },
    role: Some("dnsd"),
  }
  let busy = Ref(false)
  let body = process_snapshot(busy, () => [row]).unwrap()
  assert_eq(@model.ProcessSnapshot::decode(body).processes, [row])
  assert_true(process_snapshot(busy, () => fail("unavailable")) is None)
  assert_false(busy.val)
  busy.val = true
  assert_true(process_snapshot(busy, () => fail("must not collect")) is None)
}

///|
async test "cancelled process read releases the request gate" {
  let busy = Ref(false)
  let result = @async.with_timeout_opt(20, () => {
    process_snapshot(busy, () => {
      @async.sleep(1000)
      []
    })
  })
  assert_true(result is None)
  assert_false(busy.val)
  assert_true(process_snapshot(busy, () => []) is Some(_))
}

///|
async test "socket reads reject contention and release the gate after errors" {
  let busy = Ref(false)
  let snapshot : @model.SocketSnapshot = { sockets: [], ipv6_available: false, }
  let body = diagnostic_snapshot(busy, () => {
    assert_true(process_snapshot(busy, () => []) is None)
    snapshot.encode()
  }).unwrap()
  assert_eq(@model.SocketSnapshot::decode(body), snapshot)
  assert_true(diagnostic_snapshot(busy, () => fail("no table")) is None)
  assert_false(busy.val)
}
