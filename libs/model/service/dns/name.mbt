///|
/// Read a network-order word inside a previously checked span.
fn get16(data : BytesView, offset : Int32) -> Int32 {
  (data[offset].to_int() << 8) | data[offset + 1].to_int()
}

///|
fn put16(out : Array[Byte], value : Int32) -> Unit {
  out.push((value >> 8).to_byte())
  out.push(value.to_byte())
}

///|
fn fold_label(byte : Byte) -> Byte {
  if byte is (b'A'..<=b'Z') {
    byte + 32
  } else {
    byte
  }
}

///|
/// Return a canonical wire name and the next position in the original
/// packet. RFC 1035 §4.1.4 permits pointers to prior occurrences. Every
/// jump reduces the readable prefix and at most 16 jumps are allowed.
fn read_name(data : BytesView, start : Int32) -> (Bytes, Int32)? {
  guard start >= 12 else { return None }
  let out : Array[Byte] = []
  let mut limit = data.length()
  let mut head = start
  let mut i = start
  let mut jumps = 0
  let mut next_offset = 0
  while i < limit {
    let length = data[i].to_int()
    if length == 0 {
      out.push(0)
      return Some(
        (
          Bytes::from_array(out[:]),
          if jumps == 0 {
            i + 1
          } else {
            next_offset
          },
        ),
      )
    }
    if length >= 192 {
      guard i + 1 < limit && jumps < 16 else { return None }
      let target = get16(data, i) & 0x3fff
      guard target >= 12 && target < head else { return None }
      if jumps == 0 {
        next_offset = i + 2
      }
      jumps += 1
      limit = head
      head = target
      i = target
      continue
    }
    let end = i + 1 + length
    guard length <= 63 && end <= limit && out.length() + 1 + length < 255 else {
      return None
    }
    out.push(data[i])
    for byte in data[i + 1:end] {
      out.push(fold_label(byte))
    }
    i = end
  }
  None
}

///|
/// Configuration uses printable ASCII labels with an optional final dot.
/// Preserve label boundaries in keys, including for binary wire names.
fn local_name(owner : String) -> Bytes? {
  guard owner.length() is (1..<=254) else { return None }
  let size = if owner.has_suffix(".") {
    owner.length() - 1
  } else {
    owner.length()
  }
  guard size is (1..<=253) else { return None }
  let out : Array[Byte] = [0]
  let mut label = 0
  for i in 0..<size {
    let code = owner[i].to_int()
    guard code >= 33 && code <= 126 && code != 92 else { return None }
    if code == 46 {
      guard out[label] != 0 else { return None }
      label = out.length()
      out.push(0)
    } else {
      guard out[label] < 63 else { return None }
      out[label] += 1
      out.push(fold_label(code.to_byte()))
    }
  }
  guard out[label] != 0 else { return None }
  out.push(0)
  Some(Bytes::from_array(out[:]))
}
