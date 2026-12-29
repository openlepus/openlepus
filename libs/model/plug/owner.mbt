///|
/// A fixed-width record prevents truncation, hidden suffixes and ambiguity
/// between the WPA2 passphrase and the separate six-digit power PIN.
pub fn valid_owner(record : Bytes) -> Bool {
  guard record.length() == 32 && record[24] == 10 && record[31] == 10 else {
    return false
  }
  for i in 0..<31 {
    let c = record[i]
    if i != 24 && !(c >= 48 && c <= 57) && !(i < 24 && c >= 97 && c <= 102) {
      return false
    }
  }
  true
}

///|
/// Compare the common prefix with the fixed downstream 192.0.2.0/24.
/// No lease leaves the offline hotspot available.
pub fn hotspot_overlap(ip : UInt32, mask : UInt32) -> Bool {
  ip != 0U && ((ip ^ 0xc0000200U) & mask & 0xffffff00U) == 0U
}
