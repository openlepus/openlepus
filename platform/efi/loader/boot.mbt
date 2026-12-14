///|
extern "C" fn read_word(sector : Int32, word : Int32) -> Int32 = "disk_word"

///|
extern "C" fn start(
  slot : Int32,
  trial : Int32,
  sector : Int32,
  kernel : Int32,
  archive : Int32,
) -> Int32 = "start_linux"

///|
extern "C" fn consume() -> Int32 = "consume_trial"

///|
fn load(slot : Int32, trial : Int32) -> Int32 {
  // Payloads occupy 48 MiB each, following the ESP and settings volume.
  let sector = (49 + 48 * slot) * 2048
  guard read_word(sector, 0) == 0x54534c4f else { return 1 }
  let kernel = read_word(sector, 1)
  let archive = read_word(sector, 2)
  guard kernel > 0 &&
    kernel <= 16 * 1024 * 1024 &&
    archive > 0 &&
    archive <= 31 * 1024 * 1024 else {
    return 2
  }
  start(slot, trial, sector + 1, kernel, archive)
}

///|
pub fn boot() -> Int32 {
  let confirmed = match read_word(8, 0) {
    0x214b4f41 => 0 // AOK!
    0x214b4f42 => 1 // BOK!
    _ => return load(2, 0)
  }
  // Consume the one-shot record durably before transferring control.
  let pending = read_word(9, 0)
  if pending == 0x214b4f52 { // ROK!
    ignore(consume())
    return load(2, 0)
  }
  if pending == (if confirmed == 0 { 0x214b4f42 } else { 0x214b4f41 }) &&
    consume() == 0 {
    ignore(load(1 - confirmed, 1))
  }
  ignore(load(confirmed, 0))
  load(2, 0)
}
