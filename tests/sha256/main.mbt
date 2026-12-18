///|
extern "C" fn supported() -> Bool = "hash_cpu_supported"

///|
#borrow(data, digest)
extern "C" fn firmware(
  data : Bytes,
  offset : Int32,
  size : Int32,
  digest : FixedArray[Byte],
) -> Unit = "hash_firmware"

///|
#borrow(data, digest)
extern "C" fn reference(
  data : Bytes,
  offset : Int32,
  size : Int32,
  digest : FixedArray[Byte],
) -> UInt64 = "hash_reference"

///|
extern "C" fn now() -> UInt64 = "hash_now_ns"

///|
fn verify(data : Bytes, offset : Int32, size : Int32) -> Unit {
  let expected = FixedArray::make(32, b'\x00')
  let digest = FixedArray::make(32, b'\x00')
  firmware(data, offset, size, digest)
  guard reference(data, offset, size, expected) != 0UL && digest == expected else {
    abort("U-Boot SHA-256 differs from OpenSSL")
  }
}

///|
fn milliseconds(ns : UInt64) -> String {
  let micros = (ns + 500UL) / 1000UL
  let fraction = (micros % 1000UL).to_string()
  "\{micros / 1000UL}." + "0".repeat(3 - fraction.length()) + fraction
}

///|
#export_name("hash_measure")
pub fn hash_measure() -> Unit {
  guard supported() else { abort("This comparison needs ARM64 CPUID and SHA2") }
  let kernel = 8354304
  let archive = 10865152
  let data = Bytes::from_array(
    Array::makei(kernel + archive, i => ((i * 37 + (i >> 8)) & 255).to_byte()),
  )
  for size in [0, 1, 55, 56, 63, 64, 65, 127, 128, 129] {
    verify(data, 1, size)
  }
  let expected = [FixedArray::make(32, b'\x00'), FixedArray::make(32, b'\x00')]
  let digest = [FixedArray::make(32, b'\x00'), FixedArray::make(32, b'\x00')]
  guard reference(data, 0, kernel, expected[0]) != 0UL &&
    reference(data, kernel, archive, expected[1]) != 0UL else {
    abort("OpenSSL SHA-256 failed")
  }
  let times : Array[UInt64] = []
  for i = -1; i < 20; i = i + 1 {
    let start = now()
    firmware(data, 0, kernel, digest[0])
    firmware(data, kernel, archive, digest[1])
    let elapsed = now() - start
    guard digest == expected else {
      abort("U-Boot SHA-256 differs from OpenSSL")
    }
    if i >= 0 {
      times.push(elapsed)
    }
  }
  times.sort()
  println("\{milliseconds(times[9])} | \{milliseconds(times[18])}")
}
