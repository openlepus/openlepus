///|
test "maintenance context filters private values and bounds UTF-8 bytes" {
  assert_eq(
    context_bytes(key => {
      if key == "OPENLEPUS_ROLE" {
        Some("router")
      } else {
        None
      }
    }),
    Some(b"OPENLEPUS_ROLE=router\n"),
  )
  assert_true(context_bytes(_ => Some("é".repeat(128))) is Some(_))
  for value in ["x\ny", "x\ry", "é".repeat(129)] {
    assert_true(context_bytes(_ => Some(value)) is None)
  }
}
