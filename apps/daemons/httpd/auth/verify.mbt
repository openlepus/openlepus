///|
/// Match the single admin entry made by tools/image.mbtx. The supported
/// SHA-512-crypt format has the default round count, a salt of at most
/// 16 bytes and a device password shorter than one SHA-512 digest.
pub fn verify(users : String, authorization : String) -> Bool {
  guard users.trim().split("$").to_array() is ["admin:", "6", salt, expected] &&
    !salt.is_empty() &&
    salt.length() <= 16 &&
    salt
    .iter()
    .all(c => {
      c.is_ascii_alphabetic() || c.is_ascii_digit() || c == '.' || c == '/'
    }) &&
    expected.length() == 86 &&
    authorization.split_once(" ") is Some((scheme, token)) &&
    scheme.to_lower() == "basic" &&
    token.length() <= 96 else {
    return false
  }
  let credentials = @base64.decode(token, ignore_whitespace=false) catch {
    _ => return false
  }
  guard credentials.has_prefix(b"admin:") &&
    credentials.length() > 6 &&
    credentials.length() <= 70 else {
    return false
  }
  let actual = sha512_crypt(credentials[6:], @utf8.encode(salt))
  @spec.eq(actual[:], @utf8.encode(expected)[:])
}

///|
/// SHA-crypt specification, sections 1–22. The salt and password limits
/// above let each repeated digest fit in a single 64-byte slice.
fn sha512_crypt(password : BytesView, salt : Bytes) -> Bytes {
  let h = @sha2.Hasher::new(kind=Sha512)
  fn finish() -> Bytes {
    let digest = h.finish()
    h.reset()
    digest
  }
  h.write(password)
  h.write(salt)
  h.write(password)
  let alternate = finish()
  h.write(password)
  h.write(salt)
  h.write(alternate[:password.length()])
  for bits = password.length(); bits > 0; bits = bits >> 1 {
    h.write(if bits % 2 == 0 { password } else { alternate[:] })
  }
  let mut digest = finish()
  for _ in 0..<password.length() {
    h.write(password)
  }
  let p = finish()[:password.length()]
  for _ in 0..<(16 + digest[0].to_int()) {
    h.write(salt)
  }
  let s = finish()[:salt.length()]
  for i in 0..<5000 {
    h.write(if i % 2 == 0 { digest[:] } else { p })
    if i % 3 != 0 {
      h.write(s)
    }
    if i % 7 != 0 {
      h.write(p)
    }
    h.write(if i % 2 == 0 { p } else { digest[:] })
    digest = finish()
  }
  // SHA-512-crypt transposes 21 triples, then encodes the final octet.
  let alphabet = b"./0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
  let out = @buffer.Buffer(capacity=86)
  for i in 0..<21 {
    let a = i * 22 % 63
    let b = (a + 21) % 63
    let c = (a + 42) % 63
    let word = (digest[a].to_int() << 16) |
      (digest[b].to_int() << 8) |
      digest[c].to_int()
    for shift in [0, 6, 12, 18] {
      out.write_byte(alphabet[(word >> shift) & 63])
    }
  }
  out.write_byte(alphabet[digest[63].to_int() & 63])
  out.write_byte(alphabet[digest[63].to_int() >> 6])
  out.to_bytes()
}
