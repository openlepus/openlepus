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

///|
/// New dual-slot media only. The boot adapter decodes the confirmed record
/// and validates its payload independently of the one-shot request.
#derive(Eq, Debug)
pub(all) enum CompactSlot {
  A
  B
}

///|
/// A missing or damaged record is not evidence of a fresh card.
#derive(Eq, Debug)
pub(all) enum CompactBaseline {
  Fresh
  Active(CompactSlot)
  Invalid
}

///|
/// The writer must re-probe the medium after authenticating the manifest.
/// Never choose a target while a trial is live or its status is unknown.
pub fn CompactBaseline::target(
  self : CompactBaseline,
  action : Operation,
  idle : Bool,
) -> CompactSlot? where {
  proof_ensure: result => {
    match result {
      Some(A) =>
        idle &&
        (match self {
          Fresh => same_operation(action, Install)
          Active(B) => same_operation(action, Repair)
          _ => false
        })
      Some(B) =>
        idle && same_baseline(self, Active(A)) && same_operation(action, Repair)
      None =>
        !idle ||
        (match self {
          Fresh => same_operation(action, Repair)
          Active(_) => same_operation(action, Install)
          Invalid => true
        })
    }
  },
} {
  if !idle {
    None
  } else {
    match self {
      Fresh =>
        match action {
          Install => Some(A)
          Repair => None
        }
      Active(slot) =>
        match action {
          Install => None
          Repair =>
            match slot {
              A => Some(B)
              B => Some(A)
            }
        }
      Invalid => None
    }
  }
}

///|
/// Each slot has its own receipt and trial sector in p6. The adapter
/// separately owns confirmation. Neither slot includes p8 (device state).
pub fn CompactSlot::contains(
  self : CompactSlot,
  region : CompactRegion,
  lba : Int32,
  count : Int32,
) -> Bool where {
  proof_ensure: ok => {
    ok ==
    (
      count > 0 &&
      (match self {
        A =>
          match region {
            Receipt => lba == 90112 && count == 1
            Selection => lba == 90113 && count == 1
            Fit => lba >= 131072 && lba + count <= 163840
            Root => lba >= 229376 && lba + count <= 262144
          }
        B =>
          match region {
            Receipt => lba == 90114 && count == 1
            Selection => lba == 90115 && count == 1
            Fit => lba >= 262144 && lba + count <= 294912
            Root => lba >= 294912 && lba + count <= 327680
          }
      })
    )
  },
} {
  match self {
    A => region.contains(lba, count)
    B =>
      count > 0 &&
      (match region {
        Receipt => lba == 90114 && count == 1
        Selection => lba == 90115 && count == 1
        Fit => lba >= 262144 && count <= 294912 - lba
        Root => lba >= 294912 && count <= 327680 - lba
      })
  }
}

///|
#derive(Eq, Debug)
pub(all) enum CompactHandoff {
  Rescue
  Consume(CompactSlot)
  Boot(CompactSlot)
}

///|
/// Only inspect the inactive slot's request. Consume requires a durable,
/// verified Pending -> Attempted write before transferring control. A reset
/// after that write selects the previous independently verified baseline.
pub fn CompactBaseline::handoff(
  self : CompactBaseline,
  requested : Bool,
  candidate : CompactSelection,
  verified : Bool,
) -> CompactHandoff where {
  proof_ensure: result => {
    match result {
      Rescue =>
        requested ||
        same_baseline(self, Invalid) ||
        (
          same_baseline(self, Fresh) &&
          (!verified || !same_selection(candidate, Pending))
        )
      Consume(slot) =>
        !requested &&
        verified &&
        same_selection(candidate, Pending) &&
        (match slot {
          A => same_baseline(self, Fresh) || same_baseline(self, Active(B))
          B => same_baseline(self, Active(A))
        })
      Boot(slot) =>
        !requested &&
        same_baseline(self, Active(slot)) &&
        (!verified || !same_selection(candidate, Pending))
    }
  },
} {
  if requested {
    Rescue
  } else {
    let trial = match candidate {
      Pending => verified
      _ => false
    }
    match self {
      Invalid => Rescue
      Fresh => if trial { Consume(A) } else { Rescue }
      Active(A) => if trial { Consume(B) } else { Boot(A) }
      Active(B) => if trial { Consume(A) } else { Boot(B) }
    }
  }
}
