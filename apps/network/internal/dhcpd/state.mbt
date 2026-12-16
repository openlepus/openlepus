///|
fn ipv4(value : StringView) -> UInt32 raise {
  let fields = value.split(".").to_array()
  guard fields.length() == 4 else { fail("expected IPv4 address") }
  let mut ip = 0U
  for part in fields {
    let octet = @string.parse_uint(part, radix=10)
    guard octet <= 255U && octet.to_string() == part.to_owned() else {
      fail("invalid IPv4 address")
    }
    ip = (ip << 8) | octet
  }
  ip
}

///|
fn dotted(ip : UInt32) -> String {
  "\{ip >> 24}.\{(ip >> 16) & 255U}.\{(ip >> 8) & 255U}.\{ip & 255U}"
}

///|
fn bytes_field(value : Bytes?) -> String {
  match value {
    Some(data) => @hex.encode(data)
    None => "*"
  }
}

///|
fn read_field(value : StringView) -> Bytes? raise {
  if value == "*" {
    None
  } else {
    Some(@hex.decode(value))
  }
}

///|
fn label(host : Bytes?) -> String {
  guard host is Some(bytes) else { return "*" }
  let name = @utf8.decode_lossy(bytes)
  if name.is_empty() ||
    !name
    .iter()
    .all(c => c is ('a'..<='z' | 'A'..<='Z' | '0'..<='9' | '-' | '.' | '_')) {
    "*"
  } else {
    name
  }
}

///|
/// Publish one atomic /run file. Four display columns stay compatible with
/// the router's lease reader. Private columns keep exact binary identities
/// and boot-relative deadlines across worker replacement. Declined and
/// previously assigned addresses stay protected without extra clients.
fn table(snapshot : @dhcp.Snapshot, now : UInt64, epoch : UInt64) -> String {
  let buf = StringBuilder()
  for row in snapshot.leases {
    let mac = Array::makei(6, i => @hex.encode(row.chaddr[i:i + 1])).join(":")
    let address = dotted(row.address)
    let expiry = epoch + (row.expires_at - now)
    let name = label(row.hostname)
    let id = bytes_field(row.client_id)
    let host = bytes_field(row.hostname)
    buf.write_string(
      "\{expiry} \{mac} \{address} \{name} \{id} \{host} \{row.expires_at}\n",
    )
  }
  for row in snapshot.conflicts {
    buf.write_string("#declined \{dotted(row.address)} \{row.expires_at}\n")
  }
  for row in snapshot.holds {
    buf.write_string("#held \{dotted(row.address)} \{row.expires_at}\n")
  }
  buf.to_string()
}

///|
fn table_changed(previous : @dhcp.Snapshot, next : @dhcp.Snapshot) -> Bool {
  previous.leases != next.leases ||
  previous.conflicts != next.conflicts ||
  previous.holds != next.holds
}

///|
fn recover(text : String, now : UInt64) -> @dhcp.Store raise {
  let leases : Array[@dhcp.Lease] = []
  let conflicts : Array[@dhcp.AddressHold] = []
  let holds : Array[@dhcp.AddressHold] = []
  for line in text.split("\n") {
    if line.is_empty() {
      continue
    }
    guard leases.length() + conflicts.length() + holds.length() < 4096 else {
      fail("too many DHCP records")
    }
    match line.split(" ").to_array() {
      [kind, address, deadline] if kind is ("#declined" | "#held") => {
        let row : @dhcp.AddressHold = {
          address: ipv4(address),
          expires_at: @string.parse_uint64(deadline, radix=10),
        }
        if kind == "#declined" {
          conflicts.push(row)
        } else {
          holds.push(row)
        }
      }
      [expiry, mac, address, name, id, host, deadline] => {
        ignore(@string.parse_uint64(expiry, radix=10))
        let hostname = read_field(host)
        guard name.to_owned() == label(hostname) &&
          mac.length() == 17 &&
          mac.split(":").all(octet => octet.length() == 2) else {
          fail("invalid DHCP record")
        }
        leases.push({
          address: ipv4(address),
          chaddr: @hex.decode(mac.to_owned().replace_all(old=":", new="")),
          client_id: read_field(id),
          hostname,
          expires_at: @string.parse_uint64(deadline, radix=10),
        })
      }
      _ => fail("invalid DHCP record")
    }
  }
  let store = @dhcp.Store::new(Lan, 4096, guard_second=true).unwrap()
  guard store.restore(leases, now, conflicts~, holds~) else {
    fail("invalid DHCP state")
  }
  store
}

///|
/// The maximum row includes two hex digits per identifier and hostname
/// byte, the display name and deadlines. Reject oversized imports before
/// allocating a buffer. The first activation starts without a file.
async fn read_state(path : String) -> String {
  if !@fs.exists(path) {
    return ""
  }
  let file = @fs.open(path, mode=ReadOnly)
  defer file.close()
  let size = file.size()
  guard size >= 0L && size <= 4096L * 4096L else {
    fail("oversized DHCP state")
  }
  @utf8.decode(file.read_exactly(size.to_int()))
}

///|
async fn replace(path : String, contents : String) -> Unit {
  let stage = path + ".tmp"
  @fs.write_text(stage, contents, permission=0o600)
  @fs.rename(stage, path)
}
