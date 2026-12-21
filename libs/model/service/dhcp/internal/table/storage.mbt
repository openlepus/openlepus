///|
/// A vacant slot never denotes a live address. The caller supplies a
/// private array whose occupied prefix satisfies the table invariant.
pub fn[T] insertion_at(
  rows : FixedArray[Row[T]],
  n : Int32,
  capacity : Int32,
  key : UInt32,
) -> Int32 where {
  proof_require: 0 <= n &&
  n <= rows.length() &&
  rows.length() <= capacity &&
  capacity <= 4096,
  proof_require: ordered(rows, n),
  proof_ensure: pos => {
    pos == -1 ||
    (n < capacity && 0 <= pos && pos <= n && hole(rows, n, pos, key))
  },
  proof_ensure: pos => {
    pos == -1 →
    n == capacity || (∃ j : Int32, 0 <= j && j < n && rows[j].address == key)
  },
} {
  if n == capacity {
    -1
  } else {
    let i = locate(rows, n, key)
    if i < n && rows[i].address == key {
      -1
    } else {
      i
    }
  }
}

///|
fn grow(
  n : Int32,
  limit : Int32,
) -> Int32 where {
  proof_require: 0 <= n && n < limit && limit <= 4096,
  proof_ensure: length => n < length && length <= limit,
  proof_ensure: length => length <= 4 || length <= 2 * n,
} {
  let next = if n < 2 { 4 } else { n * 2 }
  if next > limit {
    limit
  } else {
    next
  }
}

///|
/// Allocate only on growth, never to take a proof snapshot.
pub fn[T] grow_rows(
  rows : FixedArray[Row[T]],
  limit : Int32,
  vacant : Row[T],
) -> FixedArray[Row[T]] where {
  proof_require: rows.length() < limit && limit <= 4096,
  proof_require: ordered(rows, rows.length()),
  proof_ensure: result => {
    rows.length() < result.length() && result.length() <= limit
  },
  proof_ensure: result => ordered(result, rows.length()),
  proof_ensure: result => {
    ∀ i : Int32, 0 <= i && i < rows.length() → same(result[i], rows[i])
  },
} {
  let result = FixedArray::make(grow(rows.length(), limit), vacant)
  for i = 0; i < rows.length(); i = i + 1 {
    result[i] = rows[i]
  } where {
    proof_invariant: 0 <= i && i <= rows.length(),
    proof_invariant: copied(result, rows, i),
  }
  result
}

///|
pub fn[T] empty() -> FixedArray[Row[T]] where {
  proof_ensure: rows => rows.length() == 0 && ordered(rows, 0),
} {
  []
}

///|
/// Replace one state or mark its address for removal. The optional
/// observation identifies any other row before and after the update.
pub fn[T] edit(
  rows : FixedArray[Row[T]],
  n : Int32,
  i : Int32,
  value : Row[T],
  witness? : (Int32, Row[T]),
) -> Unit where {
  proof_require: 0 <= i && i < n && n <= rows.length() && n <= 4096,
  proof_require: segment(rows, 0, n),
  proof_require: value.address == 0U || value.address == rows[i].address,
  proof_require: 0 <= index_of(witness, i) && index_of(witness, i) < n,
  proof_require: index_of(witness, i) != i →
  same(rows[index_of(witness, i)], project(witness, value)),
  proof_ensure: same(rows[i], value),
  proof_ensure: index_of(witness, i) != i →
  same(rows[index_of(witness, i)], project(witness, value)),
  proof_ensure: segment(rows, 0, n),
} {
  rows[i] = value
}
