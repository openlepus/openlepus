///|
extern "C" fn read_header(sector : Int32) -> Int32 = "read_header"

///|
extern "C" fn lengths() -> UInt64 = "header_lengths"

///|
extern "C" fn start(
  slot : Int32,
  trial : Int32,
  sector : Int32,
  kernel : Int32,
  archive : Int32,
) -> Int32 = "start_linux"

///|
// Only the first word of the just-read sector is consumed.
extern "C" fn write_trial(word : Int32) -> Int32 = "write_trial"

///|
fn load(slot : Int32, trial : Int32) -> Int32 {
  // Payloads occupy 48 MiB each, following the ESP and settings volume.
  let sector = (49 + 48 * slot) * 2048
  guard read_header(sector) == 0x54534c4f else { return 1 }
  let sizes = lengths()
  let kernel = sizes.to_int()
  let archive = (sizes >> 32).to_int()
  guard kernel > 0 &&
    kernel <= 16 * 1024 * 1024 &&
    archive > 0 &&
    archive <= 31 * 1024 * 1024 else {
    return 2
  }
  let selected = if slot == 2 { 82 } else { 65 + slot } // R or A/B
  start(selected, 48 + trial, sector + 1, kernel, archive)
}

///|
pub fn boot() -> Int32 {
  let confirmed = match read_header(8) {
    0x214b4f41 => 0 // AOK!
    0x214b4f42 => 1 // BOK!
    _ => return load(2, 0)
  }
  // Consume the one-shot record durably before transferring control.
  let pending = read_header(9)
  if pending == 0x214b4f52 { // ROK!
    ignore(write_trial(0))
    return load(2, 0)
  }
  if pending == (if confirmed == 0 { 0x214b4f42 } else { 0x214b4f41 }) &&
    write_trial(0) == 0 {
    ignore(load(1 - confirmed, 1))
  }
  ignore(load(confirmed, 0))
  load(2, 0)
}
