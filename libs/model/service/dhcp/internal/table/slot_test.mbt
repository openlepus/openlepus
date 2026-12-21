///|
test "order and payload" {
  let empty : @table.Row[UInt32] = { address: 0U, state: 0U, }
  let keys = [0U, 1U, 0x7fffffffU, 0x80000000U, 0xfffffffeU, 0xffffffffU]
  for cut in 0..<=keys.length() {
    let rows = FixedArray::make(keys.length() + 1, empty)
    for i, key in keys {
      rows[i] = {
        address: (i * 2 + 1).reinterpret_as_uint(),
        state: key.lnot(),
      }
    }
    let value : @table.Row[UInt32] = {
      address: (cut * 2).reinterpret_as_uint(),
      state: 22U,
    }
    @table.insert(rows, keys.length(), cut, value)
    for i in 0..<=keys.length() {
      if i == cut {
        assert_eq(rows[i].address, (cut * 2).reinterpret_as_uint())
        assert_eq(rows[i].state, 22U)
      } else {
        let expected = keys[if i < cut { i } else { i - 1 }]
        assert_eq(
          rows[i].address,
          ((if i < cut { i } else { i - 1 }) * 2 + 1).reinterpret_as_uint(),
        )
        assert_eq(rows[i].state, expected.lnot())
      }
    }
  }
  let sorted = FixedArray::make(keys.length(), empty)
  for i, key in keys {
    sorted[i] = { address: key, state: key, }
  }
  for n in 0..<=keys.length() {
    for i, key in keys {
      assert_eq(@table.locate(sorted, n, key), i.min(n))
    }
    assert_eq(@table.locate(sorted, n, 0xf0000000U), n.min(4))
  }
}

///|
test "witness and ordinary dispatch agree at capacity" {
  let vacant : @table.Row[UInt32] = { address: 0U, state: 0U, }
  for n in [0, 1, 2, 15, 31, 127, 1023, 4095] {
    for cut in [0, n / 2, n] {
      let base = FixedArray::make(n + 1, vacant)
      for i in 0..<n {
        let key = (i * 2 + 1).reinterpret_as_uint() + 0x80000000U
        base[i] = { address: key, state: key.lnot(), }
      }
      let x : @table.Row[UInt32] = {
        address: (cut * 2).reinterpret_as_uint() + 0x80000000U,
        state: 99U,
      }
      assert_eq(@table.locate(base, n, x.address), cut)
      for idx in [0, cut, n] {
        let copy = base.copy()
        let w = if idx < cut {
          base[idx]
        } else if idx == cut {
          x
        } else {
          base[idx - 1]
        }
        @table.insert(copy, n, cut, x, witness=(idx, w))
        assert_eq(copy[idx].address, w.address)
        assert_eq(copy[idx].state, w.state)
        for i in 0..<=n {
          assert_eq(@table.locate(copy, n + 1, copy[i].address), i)
          let expected = if i < cut {
            base[i]
          } else if i == cut {
            x
          } else {
            base[i - 1]
          }
          assert_eq(copy[i].address, expected.address)
          assert_eq(copy[i].state, expected.state)
        }
      }
    }
  }
}

///|
test "compaction agrees with reference filtering for all 10-slot masks" {
  let empty : @table.Row[UInt32] = { address: 0U, state: 0U, }
  for mask in 0..<1024 {
    let before = FixedArray::make(10, empty)
    let kept = []
    for i in 0..<10 {
      let ip = 0x80000000U + i.reinterpret_as_uint()
      if (mask & (1 << i)) != 0 {
        before[i] = { address: ip, state: ip.lnot(), }
        kept.push(before[i])
      }
    }
    let m = @table.compact(before, 10, empty)
    assert_eq(m, kept.length())
    for j in 0..<m {
      assert_eq(before[j].address, kept[j].address)
      assert_eq(before[j].state, kept[j].state)
    }
    for j in m..<10 {
      assert_eq(before[j].address, 0U)
    }
  }
}

///|
test "staged prefix and capacity arithmetic" {
  let vacant : @table.Row[UInt32] = { address: 0U, state: 0U, }
  let a = FixedArray::make(4096, vacant)
  for i in 0..<4096 {
    a[i] = { address: 0x80000000U + i.reinterpret_as_uint(), state: 0U, }
  }
  let empty : FixedArray[@table.Row[UInt32]] = @table.empty()
  assert_true(@table.approve(empty, 1) is Some(_))
  assert_true(@table.approve(a, 4096) is Some(_))
  assert_true(@table.approve(a, 4095) is None)
  for cut in [1, 2048, 4095] {
    let next = a[cut]
    a[cut] = a[cut - 1]
    assert_true(@table.approve(a, 4096) is None)
    a[cut] = vacant
    assert_true(@table.approve(a, 4096) is None)
    a[cut] = next
  }
  for limit in [1, 2, 31, 4096] {
    for leases in [0, 1, limit - 1, limit, limit + 1, 2147483647] {
      for conflicts in [0, 1, limit - 1, limit, limit + 1, 2147483647] {
        for holds in [0, 1, limit - 1, limit, limit + 1, 2147483647] {
          assert_eq(
            @table.fits(limit, leases, conflicts, holds),
            leases.to_int64() + conflicts.to_int64() + holds.to_int64() <=
            limit.to_int64(),
          )
        }
      }
    }
  }
}

///|
test "grow an empty prefix, reject duplicates and preserve neighbors on edit" {
  let vacant : @table.Row[UInt32] = { address: 0U, state: 0U, }
  for limit in [1, 2, 3, 4, 7, 31, 4096] {
    let mut rows = @table.empty()
    for n in 0..<limit {
      let address = 1U + n.reinterpret_as_uint()
      assert_eq(@table.insertion_at(rows, n, limit, address), n)
      if n == rows.length() {
        rows = @table.grow_rows(rows, limit, vacant)
        assert_true(n < rows.length() && rows.length() <= limit)
        for j in 0..<n {
          assert_eq(rows[j].state, j.reinterpret_as_uint())
        }
      }
      @table.insert(rows, n, n, { address, state: address - 1U, })
      assert_eq(@table.insertion_at(rows, n + 1, limit, address), -1)
    }
    assert_eq(@table.insertion_at(rows, limit, limit, 0xffffffffU), -1)
    let keep = rows[0]
    let removed = rows[limit - 1]
    @table.edit(rows, limit, limit - 1, vacant, witness=(0, keep))
    let copy = rows.copy()
    let m = @table.compact(rows, limit, vacant, witness=keep, has=limit > 1)
    assert_eq(m, limit - 1)
    assert_eq(@table.compact(copy, limit, vacant, witness=removed), m)
    for i in 0..<m {
      assert_eq(rows[i].address, i.reinterpret_as_uint() + 1U)
      assert_eq(rows[i].state, i.reinterpret_as_uint())
      assert_eq(copy[i].address, rows[i].address)
      assert_eq(copy[i].state, rows[i].state)
    }
  }
}
