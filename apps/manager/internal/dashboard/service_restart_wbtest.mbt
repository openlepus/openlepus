///|
async test "restart validates origin, size and intent before one owner call" {
  let intent : @service.RestartIntent = {
    operation: None,
    owner: "owner",
    target: LanDns,
    epoch: 1UL,
  }
  let payload = @utf8.encode(intent.encode())
  let call : @protocol.Call = {
    kind: Change,
    target: @model.AdminAction::ServiceRestart.path(),
    address: "192.0.2.1",
    host: "device",
    origin: "https://device",
    mime: "application/json",
    english: true,
    gzip: false,
    length: payload.length(),
  }
  let mut calls = 0
  let mut busy = false
  let mut outcome : @restart.ClientResult = Result(Finished(RestartSucceeded))
  async fn request(req : @protocol.Call, data : Bytes) -> Int32 {
    let reader = @io.MemoryReader(writer => writer.write(data))
    defer reader.close()
    let response = service_restart(req, En, reader, blocked=() => busy, execute=actual => {
      calls += 1
      assert_eq(actual, intent)
      outcome
    })
    response.head.status
  }
  assert_eq(request({ ..call, origin: "https://other", }, payload), 403)
  assert_eq(request({ ..call, mime: "text/plain", }, payload), 403)
  busy = true
  assert_eq(request(call, payload), 409)
  busy = false
  assert_eq(request(call, b"{}"), 400)
  assert_eq(request(call, Bytes::make(513, 0)), 413)
  assert_eq(calls, 0)
  assert_eq(request(call, payload), 202)
  outcome = Result(Stale)
  assert_eq(request(call, payload), 409)
  outcome = Unknown
  assert_eq(request(call, payload), 503)
  assert_eq(calls, 3)
}

///|
async test "manager result checks never submit changes and reject other targets" {
  let intent : @service.SupervisorRestartIntent = {
    owner: "boot-1",
    epoch: 2UL,
    operation: "op",
    target: Manager,
  }
  let calls = []
  async fn check(
    value : @service.SupervisorRestartIntent,
    origin : String,
    query : Bool,
  ) -> Int32 {
    let data = @utf8.encode(value.encode())
    let reader = @io.MemoryReader(writer => writer.write(data))
    defer reader.close()
    let call : @protocol.Call = {
      kind: Change,
      target: if query {
        @model.AdminAction::ManagerResult.path()
      } else {
        @model.AdminAction::ManagerRestart.path()
      },
      address: "192.0.2.1",
      host: "device",
      origin,
      mime: "application/json",
      english: true,
      gzip: false,
      length: data.length(),
    }
    let result = supervised_change(call, En, reader, target=Manager, query~, execute=(
      req,
      read_only,
    ) => {
      assert_eq(req, intent)
      calls.push(read_only)
      if read_only {
        Result(Finished(RestartSucceeded))
      } else {
        Result(Accepted)
      }
    })
    result.head.status
  }
  assert_eq(check(intent, "https://other", false), 403)
  assert_eq(check({ ..intent, target: Network, }, "https://device", false), 400)
  assert_eq(check(intent, "https://device", false), 503)
  assert_eq(check(intent, "https://device", true), 202)
  assert_eq(calls, [false, true])
}
