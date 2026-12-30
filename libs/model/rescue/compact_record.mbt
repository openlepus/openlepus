///|
/// Each factory slot has a receipt followed by a selection bound to its
/// SHA-256. The receipt includes the manifest digest, never executable text.
pub struct CompactRecord {
  generation : Int32
  state : CompactSelection
}

///|
pub fn CompactSlot::receipt_sector(self : CompactSlot) -> Int32 {
  match self {
    A => 90112
    B => 90114
  }
}

///|
pub fn CompactSlot::fit_sector(self : CompactSlot) -> Int32 {
  match self {
    A => 131072
    B => 262144
  }
}

///|
pub fn CompactSlot::root_sector(self : CompactSlot) -> Int32 {
  match self {
    A => 229376
    B => 294912
  }
}

///|
pub fn CompactSlot::receipt(
  self : CompactSlot,
  generation : Int32,
  header : Bytes,
  manifest : Bytes,
) -> Bytes {
  let index = match self {
    A => 1
    B => 2
  }
  guard header.length() == 512 && manifest.length() == 32 else { return b"" }
  b"OLR3SD02" +
  (generation.to_uint64() | (index.to_uint64() << 32)).to_le_bytes() +
  header[4:12].to_owned() +
  header[32:96].to_owned() +
  manifest +
  Bytes::make(392, 0)
}

///|
/// The adapter hashes the entire receipt before calling this decoder.
pub fn CompactSlot::decode(
  self : CompactSlot,
  receipt : Bytes,
  selection : Bytes,
  digest : Bytes,
) -> CompactRecord? {
  let blank = Bytes::make(512, 0)
  if receipt == blank && selection == blank {
    return Some({ generation: 0, state: Unavailable, })
  }
  guard receipt.length() == 512 &&
    selection.length() == 512 &&
    receipt[:8] == b"OLR3SD02"[:] &&
    receipt[8:24] is [i32le(generation), i32le(index), i32le(fit), i32le(root)] &&
    generation > 0 &&
    generation <= 0x3fffffff &&
    index ==
    (match self {
      A => 1
      B => 2
    }) &&
    generation % 2 == index % 2 &&
    fit > 0 &&
    fit <= 16777216 &&
    root > 0 &&
    root <= 16777216 &&
    root % 512 == 0 &&
    receipt[120:] == blank[120:] else {
    return None
  }
  if selection == blank {
    return Some({ generation, state: Unavailable, })
  }
  guard digest.length() == 32 &&
    selection[8:40] == digest[:] &&
    selection[40:] == blank[40:] else {
    return None
  }
  let magic = selection[:8].to_owned()
  let state : CompactSelection = if magic == b"OLR3GOOD" {
    Confirmed
  } else if magic == b"OLR3PEND" {
    Pending
  } else if magic == b"OLR3TRIE" {
    Attempted
  } else {
    return None
  }
  Some({ generation, state, })
}

///|
/// Both confirmed copies remain valid until a subsequent update. Never
/// infer an active slot from a pair with an impossible generation gap.
pub fn compact_baseline(
  a : CompactRecord,
  b : CompactRecord,
) -> (CompactBaseline, Int32) {
  if a.generation <= 1 && b.generation == 0 && a.state != Confirmed {
    return (Fresh, 0)
  }
  if a.state == Confirmed &&
    (
      a.generation == b.generation + 1 ||
      (a.generation + 1 == b.generation && b.state != Confirmed)
    ) {
    return (Active(A), a.generation)
  }
  if b.state == Confirmed &&
    (
      b.generation == a.generation + 1 ||
      (b.generation + 1 == a.generation && a.state != Confirmed)
    ) {
    return (Active(B), b.generation)
  }
  (Invalid, 0)
}
