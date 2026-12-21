///|
test "confirmed ports round trip without saving learned MACs or counters" {
  let s = @switching.Switch::new(expiry_ms=100L)
  assert_true(s.configure(2, Access(1), enabled=false, isolated=false))
  assert_true(s.configure(3, Access(1), enabled=true, isolated=true))
  assert_true(s.configure(4, Access(1), enabled=true, isolated=true))
  assert_true(
    s.configure(5, Trunk(0, [4094, 1, 32]), enabled=true, isolated=false),
  )
  ignore(s.forward(1, 100L, 200L, 0L))
  let record = s.record(7)
  assert_eq(@switching.record_generation(record), 7)
  let other = @switching.Switch::new(expiry_ms=100L)
  assert_true(other.restore(record))
  assert_eq(other.counts(1), (0L, 0L))
  assert_eq(other.forward(3, 200L, 100L, 1L), 17)
  assert_eq(other.forward(2, 300L, 100L, 2L), 0)
  assert_eq(other.forward(5, 400L, 100L, 3L), 0)
  assert_eq(other.record(7), record)
}

///|
test "any corrupted byte or missing commit leaves the previous switch intact" {
  let s = @switching.Switch::new(expiry_ms=100L)
  let factory = s.record(1)
  let source = @switching.Switch::new(expiry_ms=100L)
  assert_true(source.set_enabled(1, false))
  let data = source.record(2)
  for i in 0..<data.length() {
    let old = data[i]
    data[i] = (old.to_int() ^ 1).to_byte()
    assert_false(s.restore(data))
    data[i] = old
  }
  assert_false(s.restore(FixedArray::make(112, b'\x00')))
  assert_eq(s.record(1), factory)
}

///|
test "the lab format refuses oversized membership instead of truncating it" {
  let s = @switching.Switch::new(expiry_ms=100L)
  assert_true(
    s.configure(
      5,
      Trunk(0, [1, 2, 3, 4, 5, 6, 7, 8, 9]),
      enabled=true,
      isolated=false,
    ),
  )
  assert_eq(s.record(1).length(), 0)
}
