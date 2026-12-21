///|
fn[T] accepts(
  rows : FixedArray[Row[T]],
  n : Int32,
) -> Bool where {
  proof_require: 0 <= n && n <= rows.length() && n <= 4096,
  proof_ensure: ok => ok == ordered(rows, n),
} {
  for i = 0; i < n; i = i + 1 {
    if i > 0 && rows[i - 1].address >= rows[i].address {
      break false
    }
    proof_assert ∀ j : Int32,
      0 <= j && j < i → rows[j].address < rows[i].address
  } nobreak {
    true
  } where {
    proof_invariant: 0 <= i && i <= n,
    proof_invariant: ordered(rows, i),
    proof_yield: ok => ok == ordered(rows, n),
  }
}

///|
pub fn fits(
  limit : Int32,
  leases : Int32,
  conflicts : Int32,
  holds : Int32,
) -> Bool where {
  proof_require: 1 <= limit && limit <= 4096,
  proof_require: 0 <= leases && 0 <= conflicts && 0 <= holds,
  proof_ensure: ok => ok == (leases + conflicts + holds <= limit),
} {
  leases <= limit &&
  conflicts <= limit - leases &&
  holds <= limit - leases - conflicts
}

///|
/// Return the entire checked batch or no replacement at all. The caller
/// owns the original store until this function succeeds.
pub fn[T] approve(
  rows : FixedArray[Row[T]],
  limit : Int32,
) -> FixedArray[Row[T]]? where {
  proof_require: 1 <= limit && limit <= 4096,
  proof_ensure: result => {
    match result {
      None => rows.length() > limit || !ordered(rows, rows.length())
      Some(batch) =>
        batch.length() <= limit &&
        ordered(batch, batch.length()) &&
        same(batch, rows)
    }
  },
} {
  if rows.length() <= limit && accepts(rows, rows.length()) {
    Some(rows)
  } else {
    None
  }
}
