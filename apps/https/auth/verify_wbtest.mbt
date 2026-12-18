///|
test "matching setup card, invalid credentials and unsupported password records" {
  // Fixed synthetic vectors from openssl passwd -6.
  let users = "admin:$6$abcdefghijklmnop$hPVHUjj.WkyhRiqp7p3tbWOsvshqXCC6KyDh7KJQdlM39dABsDdSmWavf/Qv3opUJiHq4IH2urKlymTdRz0yu/\n"
  let header = "Basic " +
    @base64.encode(b"admin:0123456789abcdef0123456789abcdef0123456789abcdef"[:])
  assert_true(verify(users, header))
  let other = "admin:$6$salt$ghQ6Rhatj/sug12c6v8Ao/bXUoyJ1O1SqdumufgGEO3b3NYPvm/dSWDKWfNm1VxFoFiy/cw9eRaY0xu4GDQSU/"
  assert_true(verify(other, "basic " + @base64.encode(b"admin:hello"[:])))
  for
    value in [
      "",
      "Bearer value",
      "Basic %%%",
      "Basic YWRtaW46",
      "Basic " + @base64.encode(b"admin:invalid"[:]),
      "Basic " + @base64.encode(b"guest:hello"[:]),
    ] {
    assert_false(verify(other, value))
  }
  for
    record in ["", users + other, "admin:$6$rounds=999999999$salt$hash", other] {
    assert_false(verify(record, header))
  }
}
