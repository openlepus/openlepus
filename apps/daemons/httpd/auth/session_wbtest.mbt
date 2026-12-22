///|
fn fixture(clock : () -> Int64, users : String) -> Sessions {
  let mut n = 0
  Sessions::new(users, clock~, random=() => {
    n += 1
    Some(Bytes::make(32, n.to_byte()))
  })
}

///|
test "a browser session rotates and expires on monotonic time or listener replacement" {
  let users = "openlepus:$6$salt$ghQ6Rhatj/sug12c6v8Ao/bXUoyJ1O1SqdumufgGEO3b3NYPvm/dSWDKWfNm1VxFoFiy/cw9eRaY0xu4GDQSU/"
  let mut now = 100L
  let sessions = fixture(() => now, users)
  assert_true(
    sessions.sign_in(b"username=openlepus&password=bad", "") is Err(401),
  )
  assert_true(
    sessions.sign_in(b"username=openlepus&password=%", "") is Err(400),
  )
  let form = b"password=%68ello&username=openlepus"
  let first = sessions.sign_in(form, "").unwrap()
  guard first.split_once(";") is Some((old, flags)) else {
    fail("missing cookie")
  }
  assert_eq(flags, " Path=/; Secure; HttpOnly; SameSite=Strict; Max-Age=1800")
  let second = sessions.sign_in(form, old.to_owned()).unwrap()
  guard second.split_once(";") is Some((next, _)) else {
    fail("missing cookie")
  }
  let cookie = next.to_owned()
  assert_true(next != old)
  assert_eq(sessions.remaining(old.to_owned()), 0)
  assert_eq(sessions.remaining(cookie + "; " + cookie), 0)
  assert_eq(sessions.remaining("openlepus_lang=en; " + cookie), 1800000)
  assert_eq(fixture(() => now, users).remaining(cookie), 0)
  now += LIFETIME_MS - 1L
  assert_eq(sessions.remaining(cookie), 1)
  now += 1L
  assert_eq(sessions.remaining(cookie), 0)
  let renewed = sessions.sign_in(form, "").unwrap()
  guard renewed.split_once(";") is Some((fresh, _)) else {
    fail("missing cookie")
  }
  let fresh = fresh.to_owned()
  sessions.sign_out(fresh)
  assert_eq(sessions.remaining(fresh), 0)
}

///|
test "login attempts and active sessions have independent bounds" {
  let users = "openlepus:$6$salt$ghQ6Rhatj/sug12c6v8Ao/bXUoyJ1O1SqdumufgGEO3b3NYPvm/dSWDKWfNm1VxFoFiy/cw9eRaY0xu4GDQSU/"
  let mut now = 0L
  let sessions = fixture(() => now, users)
  let form = b"username=openlepus&password=hello"
  let header = sessions.sign_in(form, "").unwrap()
  let cookie = header.split_once(";").unwrap().0.to_owned()
  for _ in 0..<7 {
    assert_true(
      sessions.sign_in(b"username=openlepus&password=wrong", "") is Err(401),
    )
  }
  assert_true(sessions.sign_in(form, "") is Err(429))
  assert_true(sessions.remaining(cookie) > 0)
  now = 10000L
  assert_true(sessions.sign_in(form, cookie) is Ok(_))
  assert_eq(sessions.remaining(cookie), 0)
  assert_true(sessions.sign_in(Bytes::make(513, b'x'), "") is Err(413))
  assert_true(
    sessions.sign_in(
      b"username=openlepus&username=openlepus&password=hello", "",
    )
    is Err(400),
  )
  now = -1L
  assert_eq(sessions.remaining(cookie), 0)
  assert_true(sessions.sign_in(form, "") is Err(503))

  now = 20000L
  let full = fixture(() => now, users)
  for i in 0..<MAX_SESSIONS {
    now = 20000L + i.to_int64() * 10000L
    assert_true(full.sign_in(form, "") is Ok(_))
  }
  now += 10000L
  assert_true(full.sign_in(form, "") is Err(503))
  now += LIFETIME_MS
  assert_true(full.sign_in(form, "") is Ok(_))
}
