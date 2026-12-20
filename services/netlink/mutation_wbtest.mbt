///|
fn mutation_ack(request : @wire.Message, code : Int32) -> Bytes raise {
  let original = @wire.encode(request)
  @wire.encode({
    header: {
      kind: 2,
      flags: 0x100,
      sequence: request.header.sequence,
      port: 0U,
    },
    payload: @wire.uint_payload(code.reinterpret_as_uint()) +
    @wire.copy_range(original, 0, 16),
  })
}

///|
async test "mutation sends a typed request and waits for its kernel acknowledgement" {
  let request = @core_netlink.LinkUp(7).request(42U)
  let response = mutation_ack(request, 0)
  let mut sends = 0
  let mut sent : (Int32, Bytes, Int32)? = None
  let result = mutate_with(
    8,
    request,
    (fd, bytes, length) => {
      sent = Some((fd, bytes, length))
      sends += 1
      0
    },
    (_, buffer, _, meta) => {
      meta[0] = 1
      for i, byte in response {
        buffer[i] = byte
      }
      response.length()
    },
  )
  assert_eq(sends, 1)
  assert_eq(
    sent,
    Some((8, @wire.encode(request), @wire.encode(request).length())),
  )
  assert_eq(result, Applied)
}

///|
async test "mutation distinguishes kernel rejection and transport failure" {
  let request = @core_netlink.LinkUp(7).request(42U)
  let response = mutation_ack(request, -13)
  let denied = mutate_with(8, request, (_, _, _) => 0, (_, buffer, _, meta) => {
    meta[0] = 1
    for i, byte in response {
      buffer[i] = byte
    }
    response.length()
  })
  assert_eq(denied, Rejected(-13))
  for mode in [0, 1, 2] {
    let failed = try {
      mutate_with(8, request, (_, _, _) => if mode == 0 { -1 } else { 0 }, (
        _,
        buffer,
        _,
        meta,
      ) => {
        meta[0] = if mode == 1 { 0 } else { 1 }
        meta[1] = if mode == 2 { 1 } else { 0 }
        for i, byte in response {
          buffer[i] = byte
        }
        response.length()
      })
      |> ignore
      false
    } catch {
      _ => true
    }
    assert_true(failed)
  }
}

///|
async test "waiting for an acknowledgement is cancellable" {
  let request = @core_netlink.LinkUp(7).request(42U)
  let cancelled = try {
    @async.with_timeout(20, () => {
      mutate_with(8, request, (_, _, _) => 0, (_, _, _, _) => -11) |> ignore
    })
    false
  } catch {
    _ => true
  }
  assert_true(cancelled)
}
