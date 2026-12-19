///|
pub fn checked_length(
  size : Int32,
  min : Int32,
  max : Int32,
) -> Int32? where {
  proof_ensure: result => {
    match result {
      Some(n) => n == size && n > 0 && n >= min && n <= max
      None => size <= 0 || size < min || size > max
    }
  },
} {
  if size > 0 && size >= min && size <= max {
    Some(size)
  } else {
    None
  }
}
