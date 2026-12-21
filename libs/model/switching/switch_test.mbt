///|
test "learn, filter, move, flood and count copies" {
  let s = @switching.Switch::new(expiry_ms=20L)
  inspect(s.forward(1, 1L, 2L, 0L), content="30")
  inspect(s.forward(2, 2L, 1L, 1L), content="1")
  inspect(s.forward(1, 3L, 1L, 2L), content="0")
  inspect(s.forward(5, 1L, 2L, 3L), content="2")
  inspect(s.forward(3, 4L, 1L, 4L), content="16")
  inspect(s.forward(4, 5L, 0xffffffffffffL, 5L), content="23")
  inspect(s.forward(5, 1L, 0x01005e000001L, 6L), content="15")
  assert_eq(s.counts(1), (2, 3))
  assert_eq(s.counts(5), (2, 3))
}

///|
test "only source sightings refresh the exact expiry deadline" {
  let s = @switching.Switch::new(expiry_ms=10L)
  ignore(s.forward(1, 1L, 2L, 0L))
  ignore(s.forward(1, 1L, 2L, 9L))
  inspect(s.forward(2, 2L, 1L, 18L), content="1")
  inspect(s.forward(2, 2L, 1L, 19L), content="29")
}

///|
test "invalid input cannot poison the table" {
  let s = @switching.Switch::new(expiry_ms=10L)
  for invalid in [0L, -1L, 0x010000000001L, 0x1000000000000L] {
    inspect(s.forward(1, invalid, 1L, 0L), content="0")
  }
  inspect(s.forward(0, 1L, 2L, 0L), content="0")
  inspect(s.forward(6, 1L, 2L, 0L), content="0")
  inspect(s.forward(1, 1L, -1L, 0L), content="0")
  assert_eq(s.counts(1), (0, 0))
  inspect(s.forward(2, 2L, 1L, 1L), content="29")
  inspect(s.forward(1, 1L, 1L, 2L), content="0")
}

///|
test "full table resolves before eviction and retains refreshed sources" {
  let s = @switching.Switch::new(expiry_ms=1000L)
  for i in 1..<65 {
    ignore(s.forward(1, i.to_int64(), 99L, i.to_int64()))
  }
  ignore(s.forward(5, 1L, 2L, 65L))
  inspect(s.forward(2, 65L, 2L, 66L), content="1")
  inspect(s.forward(2, 65L, 2L, 67L), content="29")
  inspect(s.forward(2, 65L, 1L, 68L), content="16")
}
