///|
/// Public rows keep the last observation for each binding, in first-seen
/// order. DNS also checks the original row count before trusting the table.
priv struct LeaseTable {
  rows : Array[LeaseRow]
  index : Map[(String, String), Int32]
  mut pool : @model.PoolOccupancy?
}

///|
fn LeaseTable::LeaseTable() -> LeaseTable {
  { rows: [], index: Map([]), pool: None, }
}

///|
fn lease_key(raw : StringView, address : StringView) -> (String, String) raise {
  guard @model.mac_address(raw) is Some(mac) else {
    fail("invalid lease owner")
  }
  (mac, address.to_owned())
}

///|
/// Only a seven-column binding carries boot time. Older writers stored
/// private identifiers in the two columns now filled with asterisks.
fn native_binding(
  fields : Array[StringView],
) -> ((String, String), UInt64)? raise {
  match fields {
    [_, raw, ip, _, _, _, end] =>
      Some((lease_key(raw, ip), @string.parse_uint64(end, radix=10)))
    _ => None
  }
}

///|
fn LeaseTable::add(self : LeaseTable, fields : Array[StringView]) -> Unit raise {
  match fields {
    ["#pool", _, ..] => {
      guard self.pool is None else { fail("duplicate pool summary") }
      self.pool = Some(pool_summary(fields))
      return
    }
    ["#declined" | "#held", _, ..] => return
    _ => ()
  }
  // Historical display files can contain extra spaces. Preserve the
  // original column positions for pool, hold and provider checks.
  let fields = if fields.contains("") {
    fields.filter(s => !s.is_empty())
  } else {
    fields
  }
  guard fields is [expires, raw, ip, name, ..] else {
    fail("incomplete lease record")
  }
  let (key, timing) = match native_binding(fields) {
    Some((key, end)) =>
      (key, Some((@string.parse_uint64(expires, radix=10), end)))
    None => (lease_key(raw, ip), None)
  }
  let lease : @model.Lease = {
    expires: expires.to_owned(),
    mac: key.0,
    address: key.1,
    name: if name == "*" {
      ""
    } else {
      name.to_owned()
    },
  }
  let row : LeaseRow = { lease, timing, }
  if self.index.get(key) is Some(i) {
    self.rows[i] = row
  } else {
    self.index[key] = self.rows.length()
    self.rows.push(row)
  }
}

///|
fn parse_leases(
  lines : Array[String],
) -> (Array[LeaseRow], @model.PoolOccupancy?) raise {
  let table = LeaseTable()
  for line in lines {
    if !line.is_blank() {
      table.add(line.split(" ").to_array())
    }
  }
  (table.rows, table.pool)
}

///|
/// Check each native grant before any display deduplication. Its boot
/// deadline protects the entire final second regardless of wall time.
fn conflicts(
  settings : @model.Settings,
  lines : Array[String],
  uptime : UInt64,
  epoch : UInt64,
  existing~ : Array[@model.AddressReservation] = [],
) -> Bool raise {
  let reference = LeaseTable()
  let mut invalid = None
  for line in lines {
    let fields = line.split(" ").to_array()
    // Extra separators must not hide a native deadline. Preserve strict
    // validation of seven raw columns, including a missing owner, and
    // leave metadata and legacy display rows to their original parsers.
    let binding = if fields.length() > 7 && fields.contains("") {
      fields.filter(s => !s.is_empty())
    } else {
      fields
    }
    let (address, deadline, mac) = match fields {
      ["#declined" | "#held", address, deadline] =>
        (address.to_owned(), @string.parse_uint64(deadline, radix=10), None)
      ["#declined" | "#held", ..] => fail("incomplete address hold")
      [tag, ..] if tag != "#pool" &&
        native_binding(binding) is Some(((mac, address), end)) =>
        (address, end, Some(mac))
      _ => {
        // A native conflict takes priority over errors in pool metadata
        // or reference rows, even if the invalid line comes first.
        if invalid is None && !line.is_blank() {
          reference.add(fields) catch {
            err => invalid = Some(err)
          }
        }
        continue
      }
    }
    if deadline >= uptime && settings.protects(address, mac, existing~) {
      return true
    }
  }
  if invalid is Some(err) {
    raise err
  }
  settings.lease_conflict(
    reference.rows.map(row => row.lease),
    Some(epoch),
    existing~,
  )
}
