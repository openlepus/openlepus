///|
async test "a cancelled group returns its partial reservation" {
  let pool = Budget::new()
  let pair = pool.reserve(Pair)
  assert_true(
    @async.with_timeout_opt(10, () => pool.reserve(Exclusive)) is None,
  )
  pair()
  @async.with_timeout(1000, () => {
    let exclusive = pool.reserve(Exclusive)
    assert_false(pool.slots.try_acquire())
    exclusive()
  })
}

///|
async test "two routing networks or three pairs can run together" {
  let pool = Budget::new()
  @async.with_timeout(1000, () => {
    let router = pool.reserve(Routing)
    let wan = pool.reserve(Background)
    assert_false(pool.slots.try_acquire())
    router()
    wan()
    let pairs = [pool.reserve(Pair), pool.reserve(Pair), pool.reserve(Pair)]
    assert_false(pool.slots.try_acquire())
    for release in pairs {
      release()
    }
  })
}
