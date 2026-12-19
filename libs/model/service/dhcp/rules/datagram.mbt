///|
/// A DHCP reply must fit one 1500-byte IPv4 datagram including UDP.
pub fn reply_size(
  port : Int32,
  mac_length : Int32,
  payload : Int32,
) -> Int32? where {
  proof_ensure: result => {
    match result {
      Some(total) =>
        port == 68 &&
        mac_length == 6 &&
        payload >= 240 &&
        total == payload + 28 &&
        total <= 1500
      None => port != 68 || mac_length != 6 || payload < 240 || payload > 1472
    }
  },
} {
  if port == 68 && mac_length == 6 && payload >= 240 && payload <= 1472 {
    Some(28 + payload)
  } else {
    None
  }
}
