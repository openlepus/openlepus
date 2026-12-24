///|
test "firmware result lines discard trailing protocol whitespace" {
  assert_eq(last_result("writing\nverified\n"), "verified")
  assert_eq(last_result("writing\r\nverified\r\n\t "), "verified")
  assert_eq(last_result("verified"), "verified")
  assert_eq(last_result("\n\r \t"), "")
  assert_eq(last_result(""), "")
}
