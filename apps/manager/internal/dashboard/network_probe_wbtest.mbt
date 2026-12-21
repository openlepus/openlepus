///|
async test "probe admission rejects bad origin, invalid input, oversize and contention before I/O" {
  let request : @probe.Request = Echo("192.0.2.1")
  let payload = @utf8.encode(request.encode())
  let call : @protocol.Call = {
    kind: Change,
    target: @probe.PATH,
    address: "192.0.2.120",
    host: "device",
    origin: "https://device",
    mime: "application/json",
    length: payload.length(),
    english: true,
  }
  let busy = Ref(false)
  let mut calls = 0
  async fn run(call : @protocol.Call, bytes : Bytes) -> ResultBody {
    let reader = @io.MemoryReader(writer => writer.write(bytes))
    defer reader.close()
    network_probe(call, En, reader, busy, execute=actual => {
      calls += 1
      assert_eq(actual, request)
      EchoNoReply
    })
  }
  assert_eq(run({ ..call, origin: "https://other", }, payload).head.status, 403)
  assert_eq(run({ ..call, mime: "text/plain", }, payload).head.status, 403)
  assert_eq(run(call, b"{}").head.status, 400)
  assert_eq(run(call, Bytes::make(513, 0)).head.status, 413)
  busy.val = true
  assert_eq(run(call, payload).head.status, 503)
  busy.val = false
  assert_eq(calls, 0)
  let result = run(call, payload)
  assert_eq(result.head.status, 200)
  let response = @probe.Response::decode(@utf8.decode(result.body))
  assert_eq(response.outcome, EchoNoReply)
  assert_eq(calls, 1)
  assert_false(busy.val)
}

///|
async test "probe cancellation and execution errors release the shared gate" {
  let request : @probe.Request = Echo("192.0.2.1")
  let payload = @utf8.encode(request.encode())
  let call : @protocol.Call = {
    kind: Change,
    target: @probe.PATH,
    address: "192.0.2.120",
    host: "device",
    origin: "https://device",
    mime: "application/json",
    length: payload.length(),
    english: true,
  }
  let busy = Ref(false)
  let reader = @io.MemoryReader(writer => writer.write(payload))
  defer reader.close()
  let result = @async.with_timeout_opt(20, () => {
    network_probe(call, En, reader, busy, execute=_ => {
      @async.sleep(1000)
      EchoNoReply
    })
  })
  assert_true(result is None)
  assert_false(busy.val)
  let failed = @io.MemoryReader(writer => writer.write(payload))
  defer failed.close()
  let result = network_probe(call, En, failed, busy, execute=_ => {
    fail("socket denied")
  })
  assert_eq(
    @probe.Response::decode(@utf8.decode(result.body)).outcome,
    Unavailable,
  )
  assert_false(busy.val)
}

///|
test "DNS records keep protocol errors and untrusted names as data" {
  assert_eq(probe_name(b"\x04a\x1b.b\x00"), "a??b")
  assert_eq(probe_name(b"\x10short"), "?")
  let record = probe_record({
    owner: b"\x04host\x00",
    value: Address4(b"\xc0\x00\x02\x01"),
  })
  assert_eq(record, { owner: "host", kind: A, value: "192.0.2.1", })
}
