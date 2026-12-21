///|
/// Compare the complete projection. Derived Eq is unavailable in contracts.
fn unchanged(
  a : Cell,
  b : Cell,
) -> Bool where {
  proof_ensure: equal => equal == same(a, b),
} {
  match (a, b) {
    (Free, Free) => true
    (Checking(x, t, d), Checking(y, s, e)) => x == y && t == s && d == e
    (Pending(x, d), Pending(y, e)) => x == y && d == e
    (Held(d), Held(e)) => d == e
    (Quarantined(d), Quarantined(e)) => d == e
    (Assigned(x, d, None), Assigned(y, e, None)) => x == y && d == e
    (Assigned(x, d, Some(p)), Assigned(y, e, Some(q))) =>
      x == y && d == e && p == q
    _ => false
  }
}

///|
fn move_at(
  prior : Cell,
  next : Cell,
  target : Bool,
  owner : Int32,
  now : UInt64,
  until : UInt64,
) -> Bool where {
  proof_ensure: ok => ok == moved(prior, next, target, owner, now, until),
} {
  if target {
    match (prior, next) {
      (Pending(key, deadline), Assigned(k, d, None)) =>
        key == owner && deadline > now && k == key && d == until && d > now
      _ => false
    }
  } else {
    match prior {
      Assigned(k, d, _) if k == owner =>
        match next {
          Held(e) => e == d
          _ => false
        }
      _ => unchanged(prior, next)
    }
  }
}

///|
/// Check all addresses including unchanged cells. No selection or writes.
pub fn transfer(
  before : FixedArray[Cell],
  after : FixedArray[Cell],
  pos : Int32,
  owner : Int32,
  now : UInt64,
  until : UInt64,
) -> Bool where {
  proof_require: before.length() == after.length(),
  proof_require: 0 <= pos && pos < before.length() && before.length() <= 4096,
  proof_ensure: ok => {
    ok == prefix(before, after, before.length(), pos, owner, now, until)
  },
} {
  for i = 0; i < before.length(); i = i + 1 {
    if !move_at(before[i], after[i], i == pos, owner, now, until) {
      break false
    }
    proof_assert moved(before[i], after[i], i == pos, owner, now, until)
    proof_assert prefix(before, after, i + 1, pos, owner, now, until)
  } nobreak {
    true
  } where {
    proof_invariant: 0 <= i && i <= before.length(),
    proof_invariant: prefix(before, after, i, pos, owner, now, until),
    proof_yield: ok => {
      ok == prefix(before, after, before.length(), pos, owner, now, until)
    },
  }
}
