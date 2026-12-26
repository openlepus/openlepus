///|
test "worker bindings match the complete address within the record limit" {
  let address = b"255.255.255.255"
  assert_true(same_binding(address, address))
  assert_false(same_binding(address, address + b"0"))
  assert_false(same_binding(address + b"0", address + b"0"))
  assert_false(same_binding(b"10.42.0.1", b"10.43.0.1"))
  assert_false(same_binding(b"10.42.0.1", b"10.42.0.1\x00"))
}
