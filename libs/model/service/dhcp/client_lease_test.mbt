///|
test "client deadlines use request transmission and reject stale grants" {
  assert_eq(
    @dhcp.client_deadlines(8U, None, None, 1000UL, 3000UL),
    Some({
      renew_at: Some(5000UL),
      rebind_at: Some(8000UL),
      expires_at: Some(9000UL),
    }),
  )
  assert_eq(
    @dhcp.client_deadlines(8U, Some(2U), Some(6U), 1000UL, 3000UL),
    Some({
      renew_at: Some(3000UL),
      rebind_at: Some(7000UL),
      expires_at: Some(9000UL),
    }),
  )
  let last = 0xffffffffffffffffUL
  assert_eq(
    @dhcp.client_deadlines(8U, None, None, last - 8000UL, last - 1UL),
    Some({
      renew_at: Some(last - 4000UL),
      rebind_at: Some(last - 1000UL),
      expires_at: Some(last),
    }),
  )
  assert_true(
    @dhcp.client_deadlines(8U, None, None, last - 7999UL, last - 1UL) is None,
  )
  assert_true(@dhcp.client_deadlines(8U, None, None, 1000UL, 9000UL) is None)
  assert_true(
    @dhcp.client_deadlines(8U, Some(7U), Some(6U), 1000UL, 3000UL) is None,
  )
  assert_true(
    @dhcp.client_deadlines(8U, Some(0U), None, 1000UL, 3000UL) is None,
  )
  assert_true(
    @dhcp.client_deadlines(8U, None, Some(8U), 1000UL, 3000UL) is None,
  )
  assert_true(@dhcp.client_deadlines(0U, None, None, 1000UL, 3000UL) is None)
  assert_true(@dhcp.client_deadlines(8U, None, None, 1000UL, 999UL) is None)
  assert_true(
    @dhcp.client_deadlines(
      8U,
      None,
      None,
      0xffffffffffffffffUL - 10UL,
      0xffffffffffffffffUL - 10UL,
    )
    is None,
  )
  assert_eq(
    @dhcp.client_deadlines(0xffffffffU, None, None, 1UL, 2UL),
    Some({ renew_at: None, rebind_at: None, expires_at: None, }),
  )
  assert_eq(
    @dhcp.client_deadlines(
      0xffffffffU,
      Some(0xffffffffU),
      Some(0xffffffffU),
      1UL,
      2UL,
    ),
    Some({ renew_at: None, rebind_at: None, expires_at: None, }),
  )
  assert_true(
    @dhcp.client_deadlines(0xffffffffU, Some(0xffffffffU), Some(2U), 1UL, 2UL)
    is None,
  )
  assert_true(
    @dhcp.client_deadlines(0xffffffffU, Some(0U), None, 1UL, 2UL) is None,
  )
  assert_eq(
    @dhcp.client_deadlines(0xffffffffU, Some(2U), Some(6U), 1000UL, 3000UL),
    Some({ renew_at: Some(3000UL), rebind_at: Some(7000UL), expires_at: None, }),
  )
  assert_true(
    @dhcp.client_deadlines(0xffffffffU, Some(7U), Some(6U), 1000UL, 3000UL)
    is None,
  )
}

///|
test "client validates transaction, hardware, optional identifier and server" {
  let packet = client_reply_fixture(b"\x35\x01\x05\x36\x04\xc0\x00\x02\x01\xff")
  let reply = @dhcp.parse_client_reply(packet[:]).unwrap()
  let mac = b"\x02\x00\x00\x00\x00\x07"
  assert_true(
    @dhcp.client_reply_matches(reply, 0x89abcdefU, mac, Some(0xc0000201U)),
  )
  assert_true(@dhcp.client_reply_matches(reply, 0x89abcdefU, mac, None))
  assert_false(@dhcp.client_reply_matches(reply, 1U, mac, None))
  assert_false(
    @dhcp.client_reply_matches(
      reply,
      0x89abcdefU,
      b"\x02\x00\x00\x00\x00\x08",
      None,
    ),
  )
  assert_false(
    @dhcp.client_reply_matches(reply, 0x89abcdefU, mac, Some(0xc0000202U)),
  )
  let matching = { ..reply, client_id: Some(b"\x01\x02\x00\x00\x00\x00\x07"), }
  assert_true(@dhcp.client_reply_matches(matching, 0x89abcdefU, mac, None))
  let wrong = { ..reply, client_id: Some(b"\x01\x02\x00\x00\x00\x00\x08"), }
  assert_false(@dhcp.client_reply_matches(wrong, 0x89abcdefU, mac, None))
}
