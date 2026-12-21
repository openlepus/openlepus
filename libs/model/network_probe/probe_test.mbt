///|
test "probe requests accept only bounded numeric targets and DNS questions" {
  for
    request in [
      @network_probe.Request::Echo("192.0.2.1"),
      Resolve(name="router.lan", resolver=None, ipv6=false),
      Resolve(name="example.com.", resolver=Some("192.0.2.53"), ipv6=true),
    ] {
    assert_eq(@network_probe.Request::decode(request.encode()), request)
  }
  for
    request in [
      @network_probe.Request::Echo("example.com"),
      Echo("192.0.2.999"),
      Echo("192.000.2.1"),
      Resolve(name="bad\nname", resolver=None, ipv6=false),
      Resolve(name="example.com", resolver=Some("224.0.0.1"), ipv6=false),
      Resolve(name="example.com", resolver=Some("192.0.2.1:5353"), ipv6=false),
    ] {
    assert_false(request.valid())
  }
}

///|
test "completed no-reply and transport failure remain different" {
  for
    outcome in [
      @network_probe.Outcome::EchoReply(12L),
      EchoNoReply,
      Unavailable,
    ] {
    let response : @network_probe.Response = {
      request: Echo("192.0.2.1"),
      outcome,
    }
    assert_eq(@network_probe.Response::decode(response.encode()), response)
  }
  let response : @network_probe.Response = {
    request: Resolve(name="example.com", resolver=None, ipv6=false),
    outcome: DnsAnswer(resolver="192.0.2.53", rcode=3, records=[]),
  }
  assert_eq(@network_probe.Response::decode(response.encode()), response)
}

///|
test "probe wire uses decimal strings for elapsed milliseconds" {
  let response : @network_probe.Response = {
    request: Echo("192.0.2.1"),
    outcome: EchoReply(12L),
  }
  inspect(
    response.encode(),
    content="{\"request\":[\"Echo\",\"192.0.2.1\"],\"outcome\":[\"EchoReply\",\"12\"]}",
  )
}

///|
test "probe responses reject partial, mismatched and unsafe observations" {
  let dns : @network_probe.Request = Resolve(
    name="example.com",
    resolver=None,
    ipv6=false,
  )
  let row : @network_probe.Record = {
    owner: "example.com",
    kind: A,
    value: "192.0.2.1",
  }
  for
    response in [
      @network_probe.Response::{
        request: Echo("192.0.2.1"),
        outcome: EchoReply(-1L),
      },
      { request: dns, outcome: EchoNoReply, },
      {
        request: dns,
        outcome: DnsAnswer(
          resolver="192.0.2.53",
          rcode=0,
          records=Array::make(129, row),
        ),
      },
      {
        request: dns,
        outcome: DnsAnswer(resolver="192.0.2.53", rcode=0, records=[
          { ..row, owner: "bad\nname", },
        ]),
      },
    ] {
    let rejected = try {
      response.encode() |> ignore
      false
    } catch {
      _ => true
    }
    assert_true(rejected)
  }
  let duplicate = "{\"request\":[\"Echo\",\"192.0.2.1\"],\"outcome\":[\"EchoNoReply\"],\"outcome\":[\"Unavailable\"]}"
  let rejected = try {
    @network_probe.Response::decode(duplicate) |> ignore
    false
  } catch {
    _ => true
  }
  assert_true(rejected)
}
