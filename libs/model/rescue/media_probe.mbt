///|
/// A platform adapter executes one bounded read or a separate full-media scan.
/// The probe never opens a device, performs I/O or authorizes a write.
#derive(Eq, Debug)
pub(all) enum MediaProbeAction {
  ReadSector(Int32)
  ScanBlank
  Done(Media)
}

///|
pub enum MediaProbePhase {
  Mbr
  Receipt
  Confirmed
  Sample(Int32)
  Marker
  SlotA
  SlotB
  FullScan
  Complete(Media)
}

///|
/// Classify one already-selected, supported-size device. `interactive` enables
/// interrupted-install receipt inspection; it is not write authorization.
/// Discovery, device identity and the full scan belong to the adapter.
pub struct MediaProbe {
  interactive : Bool
  full : Bool
  mut mbr : Bytes
  mut phase : MediaProbePhase
}

///|
pub fn MediaProbe::new(interactive~ : Bool, full~ : Bool) -> MediaProbe {
  { interactive, full, mbr: b"", phase: Mbr, }
}

///|
fn sample_sector(index : Int32) -> Int32 {
  match index {
    0 => 1
    1 => LAYOUT_SECTOR
    2 => SLOT_A_SECTOR
    3 => SLOT_B_SECTOR
    _ => DIRECT_SECTORS - 1
  }
}

///|
pub fn MediaProbe::action(self : MediaProbe) -> MediaProbeAction {
  match self.phase {
    Mbr => ReadSector(0)
    Receipt => ReadSector(RECEIPT_SECTOR)
    Confirmed => ReadSector(CONFIRMED_SECTOR)
    Sample(index) => ReadSector(sample_sector(index))
    Marker => ReadSector(LAYOUT_SECTOR)
    SlotA => ReadSector(SLOT_A_SECTOR)
    SlotB => ReadSector(SLOT_B_SECTOR)
    FullScan => ScanBlank
    Complete(result) => Done(result)
  }
}

///|
fn MediaProbe::classify_mbr(self : MediaProbe) -> Unit {
  self.phase = if self.mbr.iter().all(byte => byte == 0) {
    Sample(0)
  } else {
    Marker
  }
}

///|
/// A missing, short, unexpected or stale read fails closed as unreadable.
pub fn MediaProbe::sector(
  self : MediaProbe,
  lba : Int32,
  data : Bytes?,
) -> Unit {
  guard self.action() == ReadSector(lba) &&
    data is Some(bytes) &&
    bytes.length() == SECTOR_BYTES else {
    self.phase = Complete(Unreadable)
    return
  }
  match self.phase {
    Mbr => {
      self.mbr = bytes
      if self.interactive {
        self.phase = Receipt
      } else {
        self.classify_mbr()
      }
    }
    Receipt =>
      if bytes[:12] == b"OLRC-install"[:] {
        self.phase = Confirmed
      } else {
        self.classify_mbr()
      }
    Confirmed =>
      if bytes.iter().all(byte => byte == 0) {
        self.phase = Complete(Incomplete)
      } else {
        self.classify_mbr()
      }
    Sample(index) =>
      if bytes.iter().any(byte => byte != 0) {
        self.phase = Complete(Unsupported)
      } else if index < 4 {
        self.phase = Sample(index + 1)
      } else if self.full {
        self.phase = FullScan
      } else {
        self.phase = Complete(Unverified)
      }
    Marker =>
      if supported(self.mbr, bytes) {
        self.phase = SlotA
      } else {
        self.phase = Complete(Unsupported)
      }
    SlotA =>
      if has_header(bytes) {
        self.phase = Complete(Recognized)
      } else {
        self.phase = SlotB
      }
    SlotB =>
      self.phase = Complete(
        if has_header(bytes) {
          Recognized
        } else {
          Damaged
        },
      )
    FullScan | Complete(_) => self.phase = Complete(Unreadable)
  }
}

///|
/// A full scan must be requested separately; an error is never a blank disk.
pub fn MediaProbe::blank(self : MediaProbe, result : Bool?) -> Unit {
  guard self.phase is FullScan else {
    self.phase = Complete(Unreadable)
    return
  }
  self.phase = Complete(
    match result {
      Some(true) => Blank
      Some(false) => Unsupported
      None => Unreadable
    },
  )
}
