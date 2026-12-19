///|
test "dump requires matching completion and discards interruptions" {
  let dump = Dump::new(42U, @route.Links)
  let link = @scenarios.link()
  dump.accept(
    @wire.encode({ ..link, header: { ..link.header, sequence: 42U, }, }),
    kernel=true,
    truncated=false,
  )
  let other = @scenarios.control(3, sequence=99U)
  dump.accept(@wire.encode(other), kernel=true, truncated=false)
  assert_false(dump.interrupted())
  let pending = try {
    dump.result() |> ignore
    false
  } catch {
    _ => true
  }
  assert_true(pending)
  dump.accept(
    @wire.encode(@scenarios.control(3, sequence=42U)),
    kernel=true,
    truncated=false,
  )
  assert_eq(dump.result().length(), 1)
  let stopped = Dump::new(1U, @route.Links)
  stopped.accept(
    @wire.encode(@scenarios.control(3, sequence=1U, flags=0x10)),
    kernel=true,
    truncated=false,
  )
  assert_true(stopped.interrupted())
  assert_true(
    try {
      stopped.result() |> ignore
      false
    } catch {
      _ => true
    },
  )
}

///|
test "another transaction's interruption does not request a retry" {
  let dump = Dump::new(1U, @route.Links)
  dump.accept(
    @wire.encode(@scenarios.control(3, sequence=2U, flags=0x10)),
    kernel=true,
    truncated=false,
  )
  assert_false(dump.interrupted())
  dump.accept(
    @wire.encode(@scenarios.control(3, sequence=1U)),
    kernel=true,
    truncated=false,
  )
  assert_eq(dump.result().length(), 0)
}

///|
test "invalid and oversized datagrams permanently fail the transaction" {
  for
    (data, kernel, truncated) in [
      (b"", true, false),
      (b"x", false, false),
      (b"x", true, true),
      (Bytes::make(65537, 0), true, false),
    ] {
    let dump = Dump::new(1U, @route.Links)
    assert_true(
      try {
        dump.accept(data, kernel~, truncated~)
        false
      } catch {
        _ => true
      },
    )
    assert_true(
      try {
        dump.result() |> ignore
        false
      } catch {
        _ => true
      },
    )
  }
}

///|
test "unrelated datagrams cannot bypass the transaction budget" {
  let dump = Dump::new(7U, @route.Links)
  let unrelated = @wire.encode(@scenarios.control(3, sequence=8U))
  for _ in 0..<128 {
    dump.accept(unrelated, kernel=true, truncated=false)
  }
  assert_true(
    try {
      dump.accept(unrelated, kernel=true, truncated=false)
      false
    } catch {
      _ => true
    },
  )
  assert_true(
    try {
      dump.result() |> ignore
      false
    } catch {
      _ => true
    },
  )
}

///|
test "malformed datagram invalidates prior data" {
  let dump = Dump::new(1U, @route.Links)
  let link = @scenarios.link()
  dump.accept(
    @wire.encode({ ..link, header: { ..link.header, sequence: 1U, }, }),
    kernel=true,
    truncated=false,
  )
  assert_true(
    try {
      dump.accept(b"bad", kernel=true, truncated=false)
      false
    } catch {
      _ => true
    },
  )
  assert_true(
    try {
      dump.result() |> ignore
      false
    } catch {
      _ => true
    },
  )
}
