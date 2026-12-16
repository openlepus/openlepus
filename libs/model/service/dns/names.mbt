///|
const LAN_ZONE = b"\x03lan\x04test\x00"

///|
/// Match the experimental wired zone at a complete DNS label boundary.
pub fn Query::is_lan(self : Query) -> Bool {
  in_zone(self.name, LAN_ZONE)
}

///|
/// DHCP option 12 is untrusted. Accept one ASCII host label, optionally
/// qualified with our exact suffix. A trailing dot on a bare label names
/// a different absolute domain. The wire parser folds only ASCII A-Z.
fn host_owner(name : String) -> Bytes? {
  guard name.length() <= 73 && local_name(name) is Some(wire) else {
    return None
  }
  let end = wire[0].to_int() + 1
  guard wire[1] != b'-' && wire[end - 1] != b'-' else { return None }
  for byte in wire[1:end] {
    guard byte is (b'a'..<=b'z' | b'0'..<=b'9' | b'-') else { return None }
  }
  if wire[end:] == LAN_ZONE[:] {
    Some(wire)
  } else if end + 1 == wire.length() && !name.has_suffix(".") {
    Some(wire[:end].to_owned() + LAN_ZONE)
  } else {
    None
  }
}

///|
/// A complete current set of wired names, independent of the configured
/// record limit. An ambiguous owner stays hidden until the next snapshot.
struct LanNames {
  entries : Map[Bytes, Record?]
  visible : Int32
}

///|
/// Supply only live bindings in the selected LAN pool. Addresses use
/// network byte order. Rebuild after an expiry or any change in ownership.
///
/// ```mbt check
/// test {
///   let hosts = @dns.LanNames::new([("Desk", 0x0a2a0064U)])
///   assert_true(hosts is Some(_))
/// }
/// ```
pub fn LanNames::new(bindings : ArrayView[(String, UInt32)]) -> LanNames? {
  guard bindings.length() <= 4096 else { return None }
  let entries : Map[Bytes, Record?] = Map([])
  let mut visible = 0
  for (name, ip) in bindings {
    guard (ip >> 24) is (1..<=223) &&
      ip >> 24 != 127U &&
      host_owner(name) is Some(owner) else {
      continue
    }
    let data = address_data(ip)
    match entries.get(owner) {
      None => {
        entries[owner] = Some({ owner, qtype: 1, ttl: 0U, data, })
        visible += 1
      }
      Some(Some(record)) if record.data != data => {
        entries[owner] = None
        visible -= 1
      }
      _ => ()
    }
  }
  Some({ entries, visible, })
}
