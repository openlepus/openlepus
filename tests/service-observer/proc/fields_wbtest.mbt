///|
test "comm may contain parentheses. Exclude child CPU and reject invalid samples" {
  let header = "1 (work) (caller) S 3 5 6 0 -1 9 10 11 12 13 "
  let rest = " 16 17 18 19 20 21 199 23"
  assert_true(
    parse_stat(header + "56 19" + rest)
    is Some({ parent: 3, ticks: 75L, start: 199L, }),
  )
  assert_true(parse_stat("2 (dying) Z 1") is None)
  for
    bad in [
      header,
      header + "9223372036854775807 1" + rest,
      header + "1e2 3" + rest,
    ] {
    assert_true((Some(parse_stat(bad)) catch { _ => None }) is None)
  }
}
