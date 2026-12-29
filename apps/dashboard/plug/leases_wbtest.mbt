///|
test "DHCP names use only valid bounded display text" {
  assert_eq(lease_name("6c61622d6f6e65"), "lab-one")
  assert_eq(lease_name("e6898be69cba"), "手机")
  for raw in ["", "ff", "610062", "e280ae", "0", "xx", "61".repeat(64)] {
    assert_eq(lease_name(raw), "—")
  }
}
