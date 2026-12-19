///|
#borrow(path, out)
extern "C" fn space(path : Bytes, out : FixedArray[UInt64]) -> Int32 = "openlepus_diagnostic_space"

///|
#borrow(out)
extern "C" fn kernel_log(out : Bytes, capacity : Int32) -> Int32 = "openlepus_diagnostic_log"

///|
fn disk_space(path : String) -> Unit raise {
  let out : FixedArray[UInt64] = [0UL, 0UL, 0UL]
  println("PATH\tTOTAL_BYTES\tFREE_BYTES\tAVAILABLE_BYTES")
  let error = space(@utf8.encode(path + "\u0000"), out)
  guard error == 0 else {
    fail("filesystem reading unavailable (errno \{error})")
  }
  println("\{path}\t\{out[0]}\t\{out[1]}\t\{out[2]}")
}

///|
fn kernel_messages() -> Unit raise {
  let buffer = Bytes::make(262144, 0)
  let count = kernel_log(buffer, buffer.length())
  guard count >= 0 && count <= buffer.length() else {
    fail("kernel log unavailable (errno \{-count})")
  }
  println(@utf8.decode_lossy(buffer[:count]))
}
