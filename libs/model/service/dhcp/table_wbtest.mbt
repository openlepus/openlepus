///|
/// Exercise actual growth, marking and compaction against an independent
/// address map. Held deadlines encode the exact write that created a row.
test "sparse lease storage agrees with a map across reuse and exhaustion" {
  for limit in [1, 3, 4, 5, 17, 63, 128] {
    let store = Store::new(Lan, limit).unwrap()
    assert_eq(store.rows.length(), 0)
    let live : Map[UInt32, UInt64] = Map([])
    let mut random = 0x7f23a5bcU
    for step in 0..<1200 {
      random = random * 1664525U + 1013904223U
      let key = 0x7fffffc0U + (random >> 16) % 160U
      let until = step.to_uint64() + 1UL
      if step % 107 == 106 {
        store.retain((_, row) => (row.address & 3U) != (random & 3U))
        for k in live.keys().to_array() {
          if (k & 3U) == (random & 3U) {
            live.remove(k)
          }
        }
      } else if step % 7 == 6 && live.contains(key) {
        store.set(store.find(key).unwrap(), Held(until))
        live[key] = until
      } else {
        let accepted = live.length() < limit && !live.contains(key)
        assert_eq(store.insert(key, Held(until)), accepted)
        if accepted {
          live[key] = until
        }
      }
      assert_eq(store.size, live.length())
      assert_true(
        store.size <= store.rows.length() && store.rows.length() <= limit,
      )
      assert_eq(store.find(key) is Some(_), live.contains(key))
      let mut previous = 0U
      for row in store.slots() {
        assert_true(previous < row.address)
        guard row.state is Held(deadline) else { fail("changed state") }
        assert_eq(live.get(row.address), Some(deadline))
        previous = row.address
      }
      for i in store.size..<store.rows.length() {
        assert_true(
          store.rows[i].address == 0U && store.rows[i].state is Held(0UL),
        )
      }
    }
  }
}

///|
/// Keep the final failure as late as possible. Even the clock and
/// one-shot restore permission must survive each rejected batch.
test "restore validates the last row before publishing any changes" {
  let first : Lease = {
    address: 0x80000003U,
    chaddr: b"\x02abcde",
    client_id: Some(b"client"),
    hostname: None,
    expires_at: 30UL,
  }
  let other = { ..first, address: 0x80000001U, client_id: None, }
  let duplicate = { ..first, address: 0x80000002U, chaddr: b"\x02abcdf", }
  let hold : AddressHold = { address: duplicate.address, expires_at: 20UL, }
  for guard_second in [false, true] {
    let store = Store::new(Lan, 4, guard_second~).unwrap()
    for last in [duplicate, { ..other, address: duplicate.address, }] {
      assert_false(store.restore([first, other, last], 20UL))
    }
    assert_false(
      store.restore([first, other], 20UL, holds=[
        { ..hold, expires_at: 21UL, },
        { ..hold, expires_at: 22UL, },
      ]),
    )
    assert_false(
      store.restore(
        [first, other],
        20UL,
        conflicts=[{ ..hold, expires_at: 21UL, }],
        holds=[{ address: first.address, expires_at: 22UL, }],
      ),
    )
    assert_eq(store.now, 0UL)
    assert_eq(store.size, 0)
    assert_eq(store.rows.length(), 0)
    assert_false(store.restored)
    let boundary = { ..duplicate, expires_at: 10UL, }
    assert_eq(
      store.restore([first, other, boundary], 10UL, holds=[hold]),
      !guard_second,
    )
    if guard_second {
      assert_true(store.restore([first, other], 10UL, holds=[hold]))
    }
    assert_false(store.restore([], 11UL))
    assert_eq(store.now, 10UL)
    assert_eq(store.size, 3)
    assert_true(store.rows[0].state is Assigned(a, None, None) && a == other)
    assert_true(store.rows[1].state is Held(20UL))
    assert_true(store.rows[2].state is Assigned(b, None, None) && b == first)
  }
}
