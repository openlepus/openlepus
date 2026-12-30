///|
fn media_open() -> Int32 {
  open_disk(inspect_compact.val is Some(_))
}

///|
extern "C" fn media_close() -> Unit = "media_close"

///|
#borrow(buf)
extern "C" fn sector(lba : Int32, buf : FixedArray[Byte]) -> Int32 = "media_sector"

///|
extern "C" fn blank_step(sector : Int32) -> Int32 = "media_is_blank"

///|
#borrow(text)
extern "C" fn console(text : String) -> Unit = "rescue_console"

///|
fn announce_listener(port : Int32) -> Unit {
  console("OpenLepus Rescue: SNP + lwIP listening 10.0.2.15:\{port}\r\n\u0000")
}

///|
fn announce_boot() -> Unit {
  let text = @serial.banner("Web Rescue  /  UEFI").replace(old="\n", new="\r\n")
  console("\{text}\r\n\u0000")
}
