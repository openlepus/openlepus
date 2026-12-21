///|
pub fn probe(seed : Int32) -> Int32 {
  let size = 1 + (seed & 255)
  let words = FixedArray::make(size, seed)
  words[size - 1] = seed + size
  words[0] + words[size - 1]
}

///|
/// Two-port lab only. Zero means the egress gate is closed.
pub fn egress(port : Int32, enabled : Int32) -> Int32 {
  if enabled == 0 {
    return 0
  }
  match port {
    1 => 2
    2 => 1
    _ => 0
  }
}
