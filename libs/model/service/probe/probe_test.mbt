///|
test "WR acknowledges two binary bytes and owes exactly one TM at 200 ms" {
  let p = @probe.Probe::new()
  assert_eq(p.tick(0U), None)
  let bytes = b"beforeWR\x00\xffafter"
  assert_eq(p.receive(10U, bytes[6:10]), Some(b"AC\x00\xff"))
  assert_eq(p.tick(209U), None)
  assert_eq(p.tick(210U), Some(b"TM\x00\xff"))
  assert_eq(p.tick(210U), None)
  assert_eq(p.tick(800U), None)
  assert_eq(p.receive(800U, b"WR12"[:]), Some(b"AC12"))
  assert_eq(p.tick(1100U), Some(b"TM12"))
}

///|
test "unrecognized, short and oversized datagrams leave the slot empty" {
  let p = @probe.Probe::new()
  for bytes in [b"", b"WR", b"WR1", b"WR123", b"AC12", b"TM12", b"wr12"] {
    assert_eq(p.receive(0U, bytes[:]), None)
  }
  assert_eq(p.tick(200U), None)
  assert_eq(p.receive(201U, b"WRab"[:]), Some(b"ACab"))
}

///|
test "a pending reply retains its nonce and deadline until delivered" {
  let p = @probe.Probe::new()
  assert_eq(p.receive(0U, b"WRaa"[:]), Some(b"ACaa"))
  assert_eq(p.receive(50U, b"WRaa"[:]), None)
  assert_eq(p.receive(199U, b"WRbb"[:]), None)
  assert_eq(p.receive(200U, b"WRcc"[:]), None)
  assert_eq(p.tick(200U), Some(b"TMaa"))
  assert_eq(p.receive(200U, b"WRbb"[:]), Some(b"ACbb"))
}

///|
test "the timer fires across a 32-bit millisecond clock wrap" {
  let p = @probe.Probe::new()
  assert_eq(p.receive(0xfffffffeU, b"WR01"[:]), Some(b"AC01"))
  assert_eq(p.tick(197U), None)
  assert_eq(p.tick(198U), Some(b"TM01"))
}

///|
test "stop and reset discard old replies and stale ticks" {
  let p = @probe.Probe::new()
  assert_eq(p.receive(10U, b"WR01"[:]), Some(b"AC01"))
  p.stop()
  p.stop()
  assert_eq(p.receive(100U, b"WR02"[:]), None)
  assert_eq(p.tick(210U), None)
  p.reset()
  assert_eq(p.tick(211U), None)
  assert_eq(p.receive(300U, b"WR03"[:]), Some(b"AC03"))
  p.reset()
  assert_eq(p.receive(400U, b"WR04"[:]), Some(b"AC04"))
  assert_eq(p.tick(210U), None)
  assert_eq(p.tick(500U), None)
  assert_eq(p.tick(600U), Some(b"TM04"))
}

///|
test "word and byte callers share the same binary nonce, slot and deadline" {
  let p = @probe.Probe::new()
  assert_eq(p.receive_word(0U, 0x57530000U), 0U)
  assert_eq(p.receive_word(5U, 0x57520000U), 0x41430000U)
  assert_eq(p.receive(6U, b"WRab"[:]), None)
  assert_eq(p.tick_word(204U), 0U)
  assert_eq(p.tick(205U), Some(b"TM\x00\x00"))
  assert_eq(p.receive(210U, b"WR\xff\x80"[:]), Some(b"AC\xff\x80"))
  assert_eq(p.tick_word(410U), 0x544dff80U)
  assert_eq(p.tick_word(411U), 0U)
}
