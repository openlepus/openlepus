///|
fn dotted_address(bytes : FixedArray[Byte], offset : Int32) -> String {
  "\{bytes[offset].to_int()}.\{bytes[offset + 1].to_int()}.\{bytes[offset + 2].to_int()}.\{bytes[offset + 3].to_int()}"
}

///|
/// Linux procfs prints each address word in native byte order. Supported Linux
/// targets (x86-64 and little-endian ARM64) store the low byte first. Keep the
/// old C-string boundary and uppercase-only hex admission before decoding.
fn socket_address(input : StringView, ipv6 : Bool) -> String raise {
  let input = match input.split_once("\u0000") {
    Some((prefix, _)) => prefix
    None => input
  }
  guard input.length() == (if ipv6 { 32 } else { 8 }) &&
    input.iter().all(c => c is ('0'..<='9' | 'A'..<='F')) else {
    fail("invalid socket address")
  }
  let bytes : FixedArray[Byte] = FixedArray::make(16, 0)
  for i = 0; i < input.length(); i = i + 8 {
    let word = @string.parse_uint(input[i:i + 8], radix=16)
    for j in 0..<4 {
      bytes[i / 2 + j] = (word >> (j * 8)).to_byte()
    }
  }
  if !ipv6 {
    return dotted_address(bytes, 0)
  }
  let words = FixedArray::makei(8, i => {
    (bytes[i * 2].to_int() << 8) | bytes[i * 2 + 1].to_int()
  })
  // inet_ntop compresses the first longest zero run, with at least two words.
  let mut best_start = 0
  let mut best_length = 0
  let mut start = 0
  while start < 8 {
    if words[start] != 0 {
      start += 1
      continue
    }
    let mut end = start + 1
    while end < 8 && words[end] == 0 {
      end += 1
    }
    if end - start > best_length && end - start >= 2 {
      best_start = start
      best_length = end - start
    }
    start = end
  }
  // Preserve inet_ntop's dotted suffix for compatible and mapped IPv4. A
  // seven-word zero run (e.g. ::1 or ::ffff) stays in hexadecimal notation.
  if best_start == 0 {
    if best_length == 6 {
      return "::" + dotted_address(bytes, 12)
    }
    if best_length == 5 && words[5] == 0xffff {
      return "::ffff:" + dotted_address(bytes, 12)
    }
  }
  let out = StringBuilder()
  let mut i = 0
  while i < 8 {
    if best_length > 0 && i == best_start {
      out.write_string("::")
      i += best_length
    } else {
      if i > 0 && (best_length == 0 || i != best_start + best_length) {
        out.write_char(':')
      }
      out.write_string(words[i].to_string(radix=16))
      i += 1
    }
  }
  out.to_string()
}
