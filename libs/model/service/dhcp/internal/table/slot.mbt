///|
pub(all) struct Row[T] {
  address : UInt32
  state : T
}

///|
pub fn[T] locate(
  rows : FixedArray[Row[T]],
  n : Int32,
  key : UInt32,
) -> Int32 where {
  proof_require: 0 <= n && n <= rows.length() && n <= 4096,
  proof_require: ordered(rows, n),
  proof_ensure: i => 0 <= i && i <= n,
  proof_ensure: i => i == n || rows[i].address != key → hole(rows, n, i, key),
  proof_ensure: i => {
    ∀ j : Int32, 0 <= j && j < n && rows[j].address == key → i == j
  },
  proof_ensure: i => ∀ j : Int32, 0 <= j && j < i → rows[j].address < key,
  proof_ensure: i => ∀ j : Int32, i <= j && j < n → key <= rows[j].address,
} {
  for low = 0, high = n; low < high; {
    let mid = low + (high - low) / 2
    if rows[mid].address < key {
      continue mid + 1, high
    } else {
      continue low, mid
    }
  } nobreak {
    low
  } where {
    proof_invariant: 0 <= low && low <= high && high <= n,
    proof_invariant: ∀ j : Int32, 0 <= j && j < low → rows[j].address < key,
    proof_invariant: ∀ j : Int32,
      high <= j && j < n → key <= rows[j].address,
  }
}

///|
/// Place the next displaced row in the moving gap. The optional observation
/// names an arbitrary final index and the complete row expected there.
/// Only proof clauses may inspect it. Ordinary calls track the inserted row.
pub fn[T] insert(
  rows : FixedArray[Row[T]],
  n : Int32,
  pos : Int32,
  value : Row[T],
  witness? : (Int32, Row[T]),
) -> Unit where {
  proof_require: 0 <= pos && pos <= n && n < rows.length() && n < 4096,
  proof_require: ordered(rows, n),
  proof_require: hole(rows, n, pos, value.address),
  proof_ensure: ordered(rows, n + 1),
  proof_require: 0 <= index_of(witness, pos) && index_of(witness, pos) <= n,
  proof_require: tracks(
    rows,
    pos,
    index_of(witness, pos),
    project(witness, value),
    value,
  ),
  proof_ensure: same(rows[index_of(witness, pos)], project(witness, value)),
  proof_ensure: same(rows[pos], value),
} {
  let mut carry = value
  for i = pos; i < n; i = i + 1 {
    let next = rows[i]
    rows[i] = carry
    // Split pairs into untouched indices and the two sides of the written slot.
    proof_assert ∀ j : Int32,
      ∀ k : Int32,
        0 <= j && j < k && k < n && j != i && k != i →
        rows[j].address < rows[k].address
    proof_assert ∀ j : Int32,
      0 <= j && j < i → rows[j].address < rows[i].address
    proof_assert ∀ j : Int32,
      i < j && j < n → rows[i].address < rows[j].address
    proof_assert ordered(rows, n)
    proof_assert ∀ j : Int32,
      0 <= j && j <= i → rows[j].address < next.address
    proof_assert ∀ j : Int32,
      i < j && j < n → next.address < rows[j].address
    proof_assert hole(rows, n, i + 1, next.address)
    carry = next
  } where {
    proof_invariant: pos <= i && i <= n,
    proof_invariant: ordered(rows, n),
    proof_invariant: hole(rows, n, i, carry.address),
    proof_invariant: tracks(
      rows,
      i,
      index_of(witness, pos),
      project(witness, value),
      carry,
    ),
    proof_invariant: placed(rows, pos, i, value, carry),
  }
  rows[n] = carry
}
