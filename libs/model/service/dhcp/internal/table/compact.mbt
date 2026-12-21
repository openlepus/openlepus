///|
/// Keep every nonzero row in order and clear the discarded references.
/// The proof observes membership of any complete row before and after.
/// Neither observation parameter participates in execution.
pub fn[T] compact(
  rows : FixedArray[Row[T]],
  n : Int32,
  vacant : Row[T],
  witness~ : Row[T] = vacant,
  has~ : Bool = false,
) -> Int32 where {
  proof_require: 0 <= n && n <= rows.length() && n <= 4096,
  proof_require: segment(rows, 0, n),
  proof_require: vacant.address == 0U,
  proof_require: exact(rows, 0, 0, n, witness, has),
  proof_ensure: m => 0 <= m && m <= n,
  proof_ensure: m => ordered(rows, m) && lead(rows, m),
  proof_ensure: m => cleared(rows, m, n, vacant),
  proof_ensure: m => exact(rows, m, n, n, witness, has),
} {
  let mut used = 0
  for i = 0; i < n; i = i + 1 {
    let row = rows[i]
    if row.address != 0U {
      proof_assert hole(rows, used, used, row.address)
      proof_assert crossing(rows, used, i, n, row, witness, has)
      if used != i {
        rows[used] = row
      }
      proof_assert crossing(rows, used, i, n, row, witness, has)
      // The new prefix contains the old prefix and exactly the copied row.
      proof_assert present(rows, 0, used + 1, witness) ==
        (present(rows, 0, used, witness) || same(row, witness))
      proof_assert ∀ j : Int32,
        i < j && j < n && rows[j].address != 0U →
        rows[used].address < rows[j].address
      proof_assert ordered(rows, used + 1)
      proof_assert exact(rows, used + 1, i + 1, n, witness, has)
      used = used + 1
    }
  } where {
    proof_invariant: 0 <= used && used <= i && i <= n,
    proof_invariant: ordered(rows, used),
    proof_invariant: lead(rows, used),
    proof_invariant: separates(rows, used, i, n),
    proof_invariant: segment(rows, i, n),
    proof_invariant: exact(rows, used, i, n, witness, has),
  }
  for i = used; i < n; i = i + 1 {
    rows[i] = vacant
  } where {
    proof_invariant: used <= i && i <= n,
    proof_invariant: ordered(rows, used),
    proof_invariant: lead(rows, used),
    proof_invariant: exact(rows, used, n, n, witness, has),
    proof_invariant: cleared(rows, used, i, vacant),
  }
  used
}
