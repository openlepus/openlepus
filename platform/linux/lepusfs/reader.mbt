// SPDX-License-Identifier: GPL-2.0-only

///|
/// Scalar-only kernel entry points. The caller owns all memory.
pub fn lepusfs_probe(a : Int32, b : Int32) -> Int32 {
  a + b
}

///|
/// Two (length, byte) pairs, starting at the least significant byte.
/// A zero length in either run invalidates the entire record.
pub fn lepusfs_size(encoded : UInt) -> Int32 {
  let first = encoded & 0xff
  let second = (encoded >> 16) & 0xff
  guard first != 0 && second != 0 else { return -2 }
  (first + second).reinterpret_as_int()
}

///|
/// Return a byte, -1 at EOF or -2 for a malformed record. Keep the
/// entire offset until after the bounds check, including on short files.
pub fn lepusfs_read_byte(encoded : UInt, offset : UInt64) -> Int32 {
  let size = lepusfs_size(encoded)
  guard size >= 0 else { return size }
  guard offset < size.to_uint64() else { return -1 }
  if offset < (encoded & 0xff).to_uint64() {
    ((encoded >> 8) & 0xff).reinterpret_as_int()
  } else {
    (encoded >> 24).reinterpret_as_int()
  }
}
