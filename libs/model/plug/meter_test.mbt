///|
test "BL0942 rejects damaged or late frames and integrates only adjacent samples" {
  let m = @plug.Meter::new()
  let frame : Array[Byte] = Array::make(23, 0)
  frame[0] = 0x55
  fn put(i : Int32, n : Int32) -> Unit {
    for j in 0..<3 {
      frame[i + j] = (n >> (8 * j)).to_byte()
    }
  }
  fn seal() -> Unit {
    let mut sum = 0x58
    for i in 0..<22 {
      sum += frame[i].to_int()
    }
    frame[22] = (255 - sum).to_byte()
  }
  put(1, 251213)
  put(4, 230 * 15187)
  put(10, -36 * 596)
  seal()
  assert_false(m.fresh(0L))
  assert_false(m.sample(Bytes::from_array(frame)[:22], 0L))
  assert_true(m.sample(Bytes::from_array(frame)[:], 0L))
  assert_eq(m.mv, 230000)
  assert_eq(m.ma, 1000)
  assert_eq(m.mw, 36000)
  put(10, 36 * 596)
  assert_false(m.sample(Bytes::from_array(frame)[:], 500L))
  seal()
  assert_true(m.sample(Bytes::from_array(frame)[:], 1000L))
  assert_eq(m.mwh(), 10)
  assert_false(m.sample(Bytes::from_array(frame)[:], 900L))
  assert_false(m.fresh(3001L))
  put(10, 0)
  seal()
  assert_true(m.sample(Bytes::from_array(frame)[:], 3001L))
  assert_eq(m.mw, 0)
  assert_eq(m.mwh(), 10)
}
