///|
fn at(seconds : Int64) -> @ntp.Timestamp {
  @ntp.Timestamp::from_unix_nanoseconds(seconds * 1000000000L).unwrap()
}

///|
test "NTP timestamps round trip through the Unix epoch" {
  let value = 1797552000L * 1000000000L
  let stamp = @ntp.Timestamp::from_unix_nanoseconds(value).unwrap()
  assert_eq(stamp.seconds, 4006540800U)
  assert_eq(stamp.fraction, 0U)
  assert_eq(stamp.unix_nanoseconds(), value)
  assert_eq(@ntp.Timestamp::from_unix_nanoseconds(-1L), None)
}

///|
test "a packet preserves every base header field" {
  let packet : @ntp.Packet = {
    leap: @ntp.AddSecond,
    version: 4,
    mode: @ntp.Server,
    stratum: 2,
    poll: 6,
    precision: -10,
    root_delay: 0x00010000U,
    root_dispersion: 0x00020000U,
    reference_id: 0xc0000201U,
    reference: at(1000L),
    origin: at(1001L),
    receive: at(1002L),
    transmit: at(1003L),
  }
  let encoded = packet.encode()
  assert_eq(encoded.length(), 48)
  assert_eq(@ntp.parse(encoded), Some(packet))
}

///|
test "malformed or unsupported headers are rejected" {
  let packet = @ntp.request(at(1L))
  let encoded = packet.encode()
  let short = encoded[:47].to_owned()
  assert_eq(@ntp.parse(short), None)
  let version = FixedArray::make(48, b'\x00')
  for i, byte in encoded {
    version[i] = byte
  }
  version[0] = (version[0].to_int() & 0xc7).to_byte()
  assert_eq(@ntp.parse(Bytes::from_array(version[:])), None)
  let mode = FixedArray::make(48, b'\x00')
  for i, byte in encoded {
    mode[i] = byte
  }
  mode[0] = (mode[0].to_int() & 0xf8).to_byte()
  assert_eq(@ntp.parse(Bytes::from_array(mode[:])), None)
}

///|
test "a reply is matched by its origin timestamp" {
  let asked = @ntp.request(at(10L))
  let reply = {
    ..asked,
    mode: @ntp.Server,
    stratum: 2,
    origin: asked.transmit,
  }
  assert_true(reply.answers(asked))
  assert_false({ ..reply, origin: at(11L), }.answers(asked))
  assert_false({ ..reply, mode: @ntp.Client, }.answers(asked))
}

///|
test "the four-timestamp exchange yields offset and delay" {
  let measurement = @ntp.measure(at(1000L), at(1001L), at(1001L), at(1002L)).unwrap()
  assert_eq(measurement.offset_ns, 0L)
  assert_eq(measurement.delay_ns, 2000000000L)
  let quarter = @ntp.measure(
    at(1000L),
    @ntp.Timestamp::from_unix_nanoseconds(1000500000000L).unwrap(),
    @ntp.Timestamp::from_unix_nanoseconds(1000600000000L).unwrap(),
    @ntp.Timestamp::from_unix_nanoseconds(1000600000000L).unwrap(),
  ).unwrap()
  assert_eq(quarter.offset_ns, 250000000L)
  assert_eq(quarter.delay_ns, 500000000L)
  assert_eq(@ntp.measure(at(1002L), at(1001L), at(1001L), at(1001L)), None)
}

///|
test "an unsynchronized clock never answers" {
  let asked = @ntp.request(at(10L))
  let decision = @ntp.answer(
    asked,
    @ntp.Quality::unsynchronized(),
    at(11L),
    at(12L),
    20L,
    serving=true,
  )
  assert_eq(decision, @ntp.Drop(@ntp.Unsynchronized))
}

///|
test "a synchronized clock answers with derived fields" {
  let asked = @ntp.request(at(10L))
  let reply = {
    ..asked,
    leap: @ntp.NoWarning,
    mode: @ntp.Server,
    stratum: 2,
    receive: at(11L),
    transmit: at(12L),
  }
  let measurement = @ntp.measure(at(10L), at(11L), at(12L), at(13L)).unwrap()
  let quality = @ntp.Quality::from_upstream(
    reply, measurement, 0xc0000201U, 1000L,
  ).unwrap()
  assert_eq(quality.stratum, 3)
  assert_true(quality.serves(2000L))
  assert_false(quality.serves(999L))
  match @ntp.answer(asked, quality, at(21L), at(22L), 2000L, serving=true) {
    @ntp.Reply(packet) => {
      assert_eq(packet.mode, @ntp.Server)
      assert_eq(packet.origin, asked.transmit)
      assert_eq(packet.stratum, 3)
      assert_eq(packet.reference_id, 0xc0000201U)
    }
    @ntp.Drop(_) => fail("expected a reply")
  }
}

///|
test "holdover expires and dispersion growth is bounded" {
  let quality : @ntp.Quality = {
    leap: @ntp.NoWarning,
    stratum: 2,
    root_delay: 0U,
    root_dispersion: 0U,
    reference_id: 0xc0000201U,
    reference: at(1L),
    precision: -10,
    synchronized: true,
    updated_at_boot_ms: 0L,
    error_ns: 0L,
  }
  assert_true(quality.serves(1000L))
  assert_false(quality.serves(@ntp.HOLDOVER_MS + 1L))
}

///|
test "the limiter permits a burst and refills one token per second" {
  let limiter = @ntp.Limiter::new()
  let source = 0xc0000201U
  for _ in 0..<4 {
    assert_true(limiter.allow(source, 1000L))
  }
  assert_false(limiter.allow(source, 1000L))
  assert_true(limiter.allow(source, 2000L))
}

///|
test "subsecond retries preserve the remaining token refill interval" {
  let limiter = @ntp.Limiter::new()
  for _ in 0..<4 {
    assert_true(limiter.allow(1U, 0L))
  }
  assert_false(limiter.allow(1U, 500L))
  assert_true(limiter.allow(1U, 1000L))
  assert_false(limiter.allow(1U, 1500L))
  assert_true(limiter.allow(1U, 2000L))
  assert_true(limiter.allow(1U, 5000000000000L))
}

///|
test "router quality accumulates full round trip and rejects unusable upstream quality" {
  let reply = { ..@ntp.request(at(100L)), mode: @ntp.Server, stratum: 2, }
  let measurement : @ntp.Measurement = { offset_ns: 0L, delay_ns: 200000000L, }
  let quality = @ntp.Quality::from_upstream(reply, measurement, 1U, 0L).unwrap()
  assert_eq(quality.root_delay, @ntp.short_seconds(measurement.delay_ns))
  assert_eq(
    @ntp.Quality::from_upstream(
      { ..reply, root_dispersion: 0xffffffffU, },
      measurement,
      1U,
      0L,
    ),
    None,
  )
  assert_eq(
    @ntp.Quality::from_upstream(
      { ..reply, root_delay: 0x80000000U, },
      measurement,
      1U,
      0L,
    ),
    None,
  )
  assert_false({ ..quality, error_ns: 2000000000L, }.serves(0L))
}
