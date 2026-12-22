///|
test "matching setup card, invalid credentials and unsupported password records" {
  // Fixed synthetic vectors from openssl passwd -6.
  let users = "openlepus:$6$abcdefghijklmnop$hPVHUjj.WkyhRiqp7p3tbWOsvshqXCC6KyDh7KJQdlM39dABsDdSmWavf/Qv3opUJiHq4IH2urKlymTdRz0yu/\n"
  let password = b"0123456789abcdef0123456789abcdef0123456789abcdef"
  assert_true(verify(users, b"openlepus", password))
  let other = "openlepus:$6$salt$ghQ6Rhatj/sug12c6v8Ao/bXUoyJ1O1SqdumufgGEO3b3NYPvm/dSWDKWfNm1VxFoFiy/cw9eRaY0xu4GDQSU/"
  assert_true(verify(other, b"openlepus", b"hello"))
  assert_false(verify(other, b"admin", b"hello"))
  assert_false(
    verify(
      other.replace_all(old="openlepus:", new="admin:"),
      b"admin",
      b"hello",
    ),
  )
  assert_false(verify(other, b"guest", b"hello"))
  assert_false(verify(other, b"openlepus", b""))
  assert_false(verify(other, b"openlepus", b"invalid"))
  for
    record in ["", users + other, "admin:$6$rounds=999999999$salt$hash", other] {
    assert_false(verify(record, b"openlepus", password))
  }
}
