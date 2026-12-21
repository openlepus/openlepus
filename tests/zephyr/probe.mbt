///|
pub fn probe(seed : Int32) -> Int32 {
  let size = 1 + (seed & 255)
  let words = FixedArray::make(size, seed)
  words[size - 1] = seed + size
  words[0] + words[size - 1]
}

///|
/// Short expiry for the QEMU lab.
let bridge : Switch = Switch::new(expiry_ms=3000L)

///|
pub fn egress(port : Int32, src : Int64, dst : Int64, now : Int64) -> Int32 {
  bridge.forward(port, src, dst, now)
}

///|
pub fn count(port : Int32, tx : Int32) -> Int64 {
  let (received, sent) = bridge.counts(port)
  if tx == 0 {
    received
  } else {
    sent
  }
}
