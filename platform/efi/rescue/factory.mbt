///|
#borrow(cert, secret, sizes)
extern "C" fn generate_credentials(
  cert : FixedArray[Byte],
  secret : FixedArray[Byte],
  sizes : FixedArray[Int32],
) -> Int32 = "rescue_generate_credentials"

///|
#borrow(cert, secret, fingerprint)
extern "C" fn load_credentials(
  cert : FixedArray[Byte],
  secret : FixedArray[Byte],
  cn : Int32,
  kn : Int32,
  fingerprint : FixedArray[Byte],
) -> Int32 = "rescue_load_credentials"

///|
#borrow(record)
extern "C" fn save_identity(
  lba : Int32,
  count : Int32,
  record : Bytes,
) -> Int32 = "media_write"

///|
#borrow(options)
extern "C" fn boot_options(options : FixedArray[Byte]) -> Int32 = "rescue_boot_options"

///|
// U-Boot passes the selected interface address as the only UTF-16 option.
fn selected_mac() -> Bytes? {
  let options = FixedArray::make(36, b'\x00')
  guard boot_options(options) == 0 else { return None }
  let mac = FixedArray::make(6, b'\x00')
  for i in 0..<18 {
    guard options[i * 2 + 1] == 0 else { return None }
    let c = options[i * 2].to_int()
    if i % 3 == 2 {
      guard c == (if i == 17 { 0 } else { 58 }) else { return None }
      continue
    }
    let digit = match c {
      48..<=57 => c - 48
      65..<=70 => c - 55
      97..<=102 => c - 87
      _ => return None
    }
    mac[i / 3] = (mac[i / 3].to_int() * 16 + digit).to_byte()
  }
  let address = Bytes::from_array(mac[:])
  guard address != Bytes::make(6, 0) && (address[0].to_int() & 1) == 0 else {
    return None
  }
  Some(address)
}

///|
/// Only an explicit marker on a verified Compact disk authorizes enrollment.
/// A power cut before the commit can retry. A damaged commit never authorizes
/// generating a different identity.
fn factory_identity() -> Bool {
  guard selected_mac() is Some(address) else { return false }
  rescue_mac.val = address
  guard media_open() == 1 else { return false }
  defer media_close()
  // A trial blocks uploads, but must not lock out read-only diagnostics.
  guard compact_probe() is (Incomplete | Recognized | Damaged | Unavailable) else {
    return false
  }
  let header = FixedArray::make(512, b'\x00')
  guard sector(90116, header) == 0 else { return false }
  let cert = FixedArray::make(512, b'\x00')
  let secret = FixedArray::make(512, b'\x00')
  let hash = FixedArray::make(32, b'\x00')
  if Bytes::from_array(header[:]) == b"OLR3INIT" + Bytes::make(504, 0) {
    let sizes = FixedArray::make(2, 0)
    guard generate_credentials(cert, secret, sizes) == 0 else { return false }
    let data = Bytes::from_array(cert[:]) + Bytes::from_array(secret[:])
    guard save_identity(90117, 2, data) == 0 &&
      media_digest(90117, 2, hash) == 0 else {
      return false
    }
    let record = b"OLR3TLS1" +
      (sizes[0].to_uint64() | (sizes[1].to_uint64() << 32)).to_le_bytes() +
      Bytes::from_array(hash[:]) +
      Bytes::make(464, 0)
    guard save_identity(90116, 1, record) == 0 && sector(90116, header) == 0 else {
      return false
    }
  }
  let record = Bytes::from_array(header[:])
  guard record[:8] == b"OLR3TLS1"[:] &&
    record[8:16] is [i32le(cn), i32le(kn)] &&
    record[48:] == Bytes::make(464, 0)[:] &&
    media_digest(90117, 2, hash) == 0 &&
    record[16:48] == Bytes::from_array(hash[:])[:] &&
    sector(90117, cert) == 0 &&
    sector(90118, secret) == 0 else {
    return false
  }
  guard load_credentials(cert, secret, cn, kn, hash) == 0 else { return false }
  let fingerprint = StringBuilder()
  for byte in hash {
    fingerprint.write_string(
      byte.to_int().to_string(radix=16).pad_start(2, '0'),
    )
  }
  console(
    "OpenLepus Rescue certificate SHA256 \{fingerprint.to_string()}\r\n\u0000",
  )
  true
}

///|
fn init {
  prepare_identity.val = Some(() => {
    guard factory_identity() else {
      console("OpenLepus Rescue: identity unavailable\r\n\u0000")
      return false
    }
    true
  })
}
