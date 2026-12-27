///|
/// The Compact installer uses absolute 512-byte sectors on a verified disk.
/// Range checks alone never authorize a write.
#derive(Eq, Debug)
pub(all) enum CompactRegion {
  Receipt
  Selection
  Fit
  Root
}

///|
/// Reject empty writes and crossing a boundary, even on integer overflow.
/// Compare the count with the remaining space before computing an end LBA.
///
/// ```mbt check
/// test {
///   assert_true(@rescue.CompactRegion::Fit.contains(131072, 1))
/// }
/// ```
pub fn CompactRegion::contains(
  self : CompactRegion,
  lba : Int32,
  count : Int32,
) -> Bool where {
  proof_ensure: ok => {
    ok ==
    (
      count > 0 &&
      (match self {
        Receipt => lba == 90112 && count == 1
        Selection => lba == 90113 && count == 1
        Fit => lba >= 131072 && lba + count <= 163840
        Root => lba >= 229376 && lba + count <= 262144
      })
    )
  },
} {
  if count <= 0 {
    false
  } else {
    match self {
      Receipt => lba == 90112 && count == 1
      Selection => lba == 90113 && count == 1
      Fit => lba >= 131072 && count <= 163840 - lba
      Root => lba >= 229376 && count <= 262144 - lba
    }
  }
}

///|
/// Only a verified, complete installation can publish Pending. Before
/// handing off a trial, persist Attempted and verify it by readback.
#derive(Eq, Debug)
pub(all) enum CompactSelection {
  Unavailable
  Pending
  Attempted
  Confirmed
}

///|
#derive(Eq, Debug)
pub(all) enum CompactBoot {
  Rescue
  ConsumeTrial
  BootConfirmed
}

///|
/// Unreadable or inconsistent records decode as Unavailable.
///
/// ```mbt check
/// test {
///   assert_eq(@rescue.CompactSelection::Attempted.boot(false, true), Rescue)
/// }
/// ```
pub fn CompactSelection::boot(
  self : CompactSelection,
  requested : Bool,
  verified : Bool,
) -> CompactBoot where {
  proof_ensure: action => {
    match action {
      Rescue =>
        requested ||
        !verified ||
        (match self {
          Unavailable | Attempted => true
          _ => false
        })
      ConsumeTrial => !requested && verified && same_selection(self, Pending)
      BootConfirmed => !requested && verified && same_selection(self, Confirmed)
    }
  },
} {
  if requested || !verified {
    Rescue
  } else {
    match self {
      Pending => ConsumeTrial
      Confirmed => BootConfirmed
      Attempted | Unavailable => Rescue
    }
  }
}
