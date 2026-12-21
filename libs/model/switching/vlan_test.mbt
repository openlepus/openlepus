///|
fn sample(tci : Int32) -> FixedArray[Byte] {
  let frame = FixedArray::make(1518, b'\x00')
  frame[0] = b'\x02'
  frame[5] = b'\x01'
  frame[6] = b'\x02'
  frame[11] = b'\x02'
  let offset = if tci < 0 {
    12
  } else {
    frame[12] = b'\x81'
    frame[14] = (tci >> 8).to_byte()
    frame[15] = tci.to_byte()
    16
  }
  frame[offset] = b'\x08'
  frame
}

///|
test "invalid port or VLAN updates leave the last valid configuration intact" {
  let s = @switching.Switch::new(expiry_ms=100L)
  assert_true(s.configure(1, Access(4094), enabled=true, isolated=false))
  assert_true(s.configure(5, Trunk(0, [4094]), enabled=true, isolated=false))
  for
    mode in [
      @switching.Access(0),
      Access(4095),
      Trunk(0, []),
      Trunk(2, [2]),
      Trunk(-1, [10]),
      Trunk(10, [12, 4095]),
    ] {
    assert_false(s.configure(1, mode, enabled=false, isolated=true))
  }
  assert_false(s.configure(6, Access(1), enabled=true, isolated=false))
  let frame = sample(-1)
  let plan = s.receive(1, frame, 1514, 0L)
  assert_eq(plan.mask, 16)
  assert_eq(plan.tagged, 16)
  let out = FixedArray::make(1518, b'\x00')
  assert_eq(plan.render(5, frame, out), 1518)
  assert_eq(out[14], b'\x0f')
  assert_eq(out[15], b'\xfe')
  assert_eq(plan.render(2, frame, out), 0)
  assert_eq(plan.render(5, frame, FixedArray::make(1517, b'\x00')), 0)
  assert_eq(s.traffic(5), (0L, 1518L, 0L))
}

///|
test "forbidden tags and malformed headers never learn a source" {
  let s = @switching.Switch::new(expiry_ms=100L)
  assert_true(s.configure(5, Trunk(0, [1]), enabled=true, isolated=false))
  for tci in [-1, 0, 0xa000, 2, 4095] {
    assert_eq(s.receive(5, sample(tci), 64, 0L).mask, 0)
  }
  let f = sample(1)
  assert_eq(s.receive(1, f, 64, 0L).mask, 0)
  for n in [-1, 13, 14, 17, 1519] {
    assert_eq(s.receive(5, f, n, 0L).mask, 0)
  }
  f[16] = b'\x81'
  assert_eq(s.receive(5, f, 64, 0L).mask, 0)
  f[16] = b'\x88'
  f[17] = b'\xa8'
  assert_eq(s.receive(5, f, 64, 0L).mask, 0)
  f[12] = b'\x88'
  f[13] = b'\xa8'
  assert_eq(s.receive(5, f, 64, 0L).mask, 0)
  assert_eq(s.traffic(5), (0L, 0L, 13L))
  assert_eq(s.forward(2, 1L, 0x020000000002L, 1L), 29)
}

///|
test "preserve priority on trunk copies and zero pad after stripping" {
  let s = @switching.Switch::new(expiry_ms=100L)
  assert_true(s.configure(4, Trunk(0, [1]), enabled=true, isolated=false))
  assert_true(s.configure(5, Trunk(0, [1]), enabled=true, isolated=false))
  let f = sample(0xb001)
  let out = FixedArray::make(1518, b'\xff')
  let plan = s.receive(5, f, 60, 1L)
  assert_eq(plan.mask, 15)
  assert_eq(plan.tagged, 8)
  assert_eq(plan.render(4, f, out), 60)
  assert_eq(out[14], b'\xb0')
  assert_eq(plan.render(1, f, out), 60)
  assert_eq(out[12], b'\x08')
  for i in 56..<60 {
    assert_eq(out[i], b'\x00')
  }
  assert_eq(s.traffic(1), (0L, 60L, 0L))
}

///|
test "per-VLAN MAC moves, disable, flush and isolation" {
  let s = @switching.Switch::new(expiry_ms=100L)
  assert_true(s.configure(3, Access(2), enabled=true, isolated=false))
  assert_true(s.configure(5, Trunk(1, [2]), enabled=true, isolated=false))
  let mac = 0x020000000001L
  ignore(s.forward(1, mac, 3L, 0L))
  ignore(s.forward(3, mac, 3L, 1L))
  assert_eq(s.receive(5, sample(-1), 60, 2L).mask, 1)
  assert_eq(s.receive(5, sample(2), 64, 3L).mask, 4)
  ignore(s.forward(2, mac, 3L, 4L))
  assert_eq(s.receive(5, sample(-1), 60, 5L).mask, 2)
  assert_eq(s.receive(5, sample(2), 64, 6L).mask, 4)
  assert_true(s.configure(2, Access(1), enabled=false, isolated=false))
  assert_eq(s.forward(2, mac, 3L, 7L), 0)
  assert_eq(s.receive(5, sample(-1), 60, 8L).mask, 9)
  assert_true(s.configure(2, Access(1), enabled=true, isolated=true))
  assert_true(s.configure(1, Access(1), enabled=true, isolated=true))
  assert_eq(s.receive(5, sample(-1), 60, 9L).mask, 11)
  assert_eq(s.forward(1, mac, 3L, 10L), 24)
  assert_eq(s.forward(2, 4L, mac, 11L), 0)
  assert_eq(s.counts(2), (2L, 3L))
}
