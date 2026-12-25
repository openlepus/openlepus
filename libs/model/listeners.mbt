///|
/// Listening TCP sockets and bound, unconnected UDP sockets in the current
/// network namespace. The snapshot does not identify socket owners.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct ListeningSocket {
  protocol : String
  address : String
  port : Int32
}

///|
/// A missing IPv6 kernel facility is reported explicitly, not as an empty table.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct SocketSnapshot {
  sockets : Array[ListeningSocket]
  ipv6_available : Bool
}

///|
pub const LISTENERS_PATH : String = "/api/v1/listeners"

///|
pub const LISTENER_LIMIT : Int32 = 4096

///|
/// Count the groups printed by inet_ntop. An embedded dotted suffix takes
/// two groups, and a double colon must stand for at least one group.
fn listener_ipv6(address : String) -> Bool {
  guard address.length() <= 45 && address.contains(":") else { return false }
  let parts = address.split(":").to_array()
  let mut groups = 0
  let mut compressed = false
  for i = 0; i < parts.length(); i = i + 1 {
    let group = parts[i]
    if group.is_empty() {
      if i == 0 {
        guard address.has_prefix("::") else { return false }
      } else if i + 1 == parts.length() {
        guard address.has_suffix("::") else { return false }
      } else {
        guard !compressed else { return false }
        compressed = true
      }
    } else if i + 1 == parts.length() && group.contains(".") {
      guard ipv4_bytes(group.to_owned()) is Some(_) else { return false }
      groups += 2
    } else {
      guard group.length() <= 4 && group.iter().all(c => c.is_ascii_hexdigit()) else {
        return false
      }
      groups += 1
    }
  }
  if compressed {
    groups < 8
  } else {
    groups == 8
  }
}

///|
fn SocketSnapshot::validate(self : SocketSnapshot) -> Unit raise {
  guard self.sockets.length() <= LISTENER_LIMIT else {
    fail("too many socket observations")
  }
  for row in self.sockets {
    guard row.port > 0 && row.port <= 65535 else { fail("invalid port") }
    match row.protocol {
      "tcp" | "udp" => {
        guard ipv4_bytes(row.address) is Some(_) else {
          fail("invalid IPv4 endpoint")
        }
      }
      "tcp6" | "udp6" => {
        // Listener addresses use inet_ntop-compatible text, including mapped IPv4.
        guard self.ipv6_available && listener_ipv6(row.address) else {
          fail("invalid IPv6 endpoint")
        }
      }
      _ => fail("unknown socket protocol")
    }
  }
}

///|
pub fn SocketSnapshot::encode(self : SocketSnapshot) -> String raise {
  self.validate()
  @json.to_json(self).stringify()
}

///|
pub fn SocketSnapshot::decode(body : String) -> SocketSnapshot raise {
  let result : SocketSnapshot = @json.from_json(
    @json.parse(body, reject_duplicate_keys=true),
  )
  result.validate()
  result
}
