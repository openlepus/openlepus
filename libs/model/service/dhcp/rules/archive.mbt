///|
/// The archive stores whole seconds left, including zero for a guarded
/// final second. Both supported limits fit the encoded 16-bit field.
#proof_pure
pub fn archive_seconds(saved : UInt64, deadline : UInt64) -> UInt64 {
  deadline - saved
}

///|
pub fn storable(
  saved : UInt64,
  deadline : UInt64,
  limit : UInt64,
) -> Bool where {
  proof_require: limit <= 3600UL,
  proof_ensure: ok => ok == (saved <= deadline && deadline - saved <= limit),
  proof_ensure: ok => !ok || archive_seconds(saved, deadline) <= 65535UL,
  proof_ensure: ok => {
    !ok || saved + archive_seconds(saved, deadline) == deadline
  },
} {
  deadline >= saved && archive_seconds(saved, deadline) <= limit
}

///|
/// The decoder compares the eight-byte archive tag with the authority's
/// tag before it reads any rows. A reboot changes time, never the owner.
pub fn archive_matches(
  same_scope : Bool,
  size : Int32,
  limit : Int32,
) -> Bool where {
  proof_ensure: accepted => accepted == (same_scope && size <= limit),
} {
  same_scope && size <= limit
}

///|
/// MoonBit models the sampled UInt64 as a mathematical integer.
pub fn restore_base(
  same_boot : Bool,
  saved : UInt64,
  now : UInt64,
) -> UInt64? where {
  proof_require: now >= 0UL,
  proof_ensure: origin => {
    match origin {
      None => saved > 0xffffffff00000000UL || (same_boot && now < saved)
      Some(base) =>
        saved <= 0xffffffff00000000UL &&
        base <= now &&
        base == (if same_boot { saved } else { 0UL })
    }
  },
} {
  if saved > 0xffffffff00000000UL || (same_boot && saved > now) {
    None
  } else if same_boot {
    Some(saved)
  } else {
    Some(0UL)
  }
}

///|
#proof_pure
pub fn restored_deadline(base : UInt64, seconds : UInt64) -> UInt64 {
  base + seconds
}
