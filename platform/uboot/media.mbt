///|
// The standalone ABI has no block device. Unknown media is never blank.
fn media_open() -> Int32 {
  -1
}

///|
fn media_close() -> Unit {
  ()
}

///|
fn sector(_lba : Int32, _buf : FixedArray[Byte]) -> Int32 {
  -1
}

///|
fn blank_step(_sector : Int32) -> Int32 {
  -1
}

///|
#borrow(text)
extern "C" fn rescue_log(text : Bytes) -> Unit = "rescue_log"

///|
fn announce_listener(port : Int32) -> Unit {
  rescue_log(
    @ascii.encode(
      "OpenLepus Rescue: U-Boot + lwIP listening 10.0.2.15:\{port}\n\u0000",
    ),
  )
}

///|
fn announce_boot() -> Unit {
  let text = @serial.banner("Web Rescue  /  U-Boot")
  rescue_log(@ascii.encode("\{text}\n\u0000"))
}
