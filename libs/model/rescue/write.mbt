///|
/// Writes still required after verification. A streamed install has
/// already stored its receipt and all blocks. A repair never provisions
/// the disk or writes the confirmed slot.
#derive(Eq, Debug)
pub(all) enum WriteStep {
  Receipt
  Identity
  Filesystems
  Image
  Marker
  PartitionTable
  Activate
  TrySlot
  Complete
  Failed
}

///|
pub fn Operation::first_write(
  self : Operation,
  streamed~ : Bool,
) -> WriteStep where {
  proof_ensure: step => {
    writes_left(self, streamed, step) == plan_length(self, streamed)
  },
} {
  match self {
    Install => if streamed { Identity } else { Receipt }
    Repair => if streamed { TrySlot } else { Image }
  }
}

///|
/// Only a successful store, flush and readback advances the plan.
/// The caller keeps operation and input format fixed for the whole run.
pub fn Operation::after_write(
  self : Operation,
  step : WriteStep,
  streamed~ : Bool,
  ok~ : Bool,
) -> WriteStep where {
  proof_ensure: next => {
    match step {
      Complete | Failed => same_step(next, step)
      _ =>
        if !ok {
          same_step(next, Failed)
        } else {
          writes_left(self, streamed, step) <= 0 ||
          writes_left(self, streamed, next) ==
          writes_left(self, streamed, step) - 1
        }
    }
  },
  proof_ensure: next => {
    !same_step(next, Complete) ||
    same_step(step, Complete) ||
    (ok && (same_step(step, Activate) || same_step(step, TrySlot)))
  },
} {
  if !ok {
    match step {
      Complete => Complete
      _ => Failed
    }
  } else {
    match step {
      Failed | Complete => step
      Receipt => Identity
      Identity => Filesystems
      Filesystems => if streamed { Marker } else { Image }
      Image =>
        match self {
          Install => Marker
          Repair => TrySlot
        }
      Marker => PartitionTable
      PartitionTable => Activate
      Activate | TrySlot => Complete
    }
  }
}

///|
/// Both the authenticated stream cursor and Linux's staged image writer
/// consume the next contiguous block of a bounded payload.
pub fn block_size(
  payload : Int32,
  offset : Int32,
) -> Int32 where {
  proof_require: 0 <= offset &&
  offset <= payload &&
  payload <= MAX_PACKAGE_BYTES,
  proof_ensure: n => 0 <= n && n <= BLOCK_BYTES && offset + n <= payload,
  proof_ensure: n => (n == 0) == (offset == payload),
  proof_ensure: n => n == BLOCK_BYTES || offset + n == payload,
} {
  let left = payload - offset
  if left > BLOCK_BYTES {
    BLOCK_BYTES
  } else {
    left
  }
}
