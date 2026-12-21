///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum NetworkTable {
  Links
  Addresses
  Routes
  Neighbors
}

///|
pub fn NetworkTable::path(self : NetworkTable) -> String {
  match self {
    Links => "/api/v1/network/links"
    Addresses => "/api/v1/network/addresses"
    Routes => "/api/v1/network/routes"
    Neighbors => "/api/v1/network/neighbors"
  }
}

///|
pub fn NetworkTable::all() -> Array[NetworkTable] {
  [Links, Addresses, Routes, Neighbors]
}

///|
pub fn NetworkTable::from_target(path : String) -> NetworkTable? {
  NetworkTable::all().iter().find_first(table => table.path() == path)
}

///|
/// Only the fields reported by the read-only ip command. No raw attributes,
/// mutation messages or kernel error text cross the management channel.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum NetworkRow {
  Link(
    index~ : Int32,
    name~ : String?,
    mtu~ : UInt32?,
    flags~ : UInt32,
    mac~ : String?,
  )
  Address(
    index~ : UInt32,
    family~ : Int32,
    address~ : String?,
    prefix~ : Int32,
    scope~ : Int32,
  )
  Route(
    family~ : Int32,
    destination~ : String?,
    prefix~ : Int32,
    gateway~ : String?,
    output~ : UInt32?,
    table~ : UInt32,
    kind~ : Int32,
  )
  Neighbor(
    family~ : Int32,
    address~ : String?,
    index~ : Int32,
    mac~ : String?,
    state~ : Int32,
  )
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct NetworkTableSnapshot {
  table : NetworkTable
  rows : Array[NetworkRow]
}

///|
fn table_field(value : String?) -> Bool {
  match value {
    None => true
    Some(s) =>
      !s.is_empty() &&
      s.length() <= 128 &&
      s.iter().all(c => c >= ' ' && c != '\u007f')
  }
}

///|
fn prefix_valid(family : Int32, prefix : Int32) -> Bool {
  prefix >= 0 && prefix <= (if family == 2 { 32 } else { 128 })
}

///|
fn NetworkTableSnapshot::validate(self : NetworkTableSnapshot) -> Unit raise {
  guard self.rows.length() <= 4096 else { fail("oversized network table") }
  for row in self.rows {
    let valid = match (self.table, row) {
      (Links, Link(index~, name~, mac~, ..)) =>
        index > 0 && table_field(name) && table_field(mac)
      (Addresses, Address(index~, family~, address~, prefix~, ..)) =>
        index > 0U && prefix_valid(family, prefix) && table_field(address)
      (Routes, Route(family~, destination~, prefix~, gateway~, ..)) =>
        prefix_valid(family, prefix) &&
        table_field(destination) &&
        table_field(gateway)
      (Neighbors, Neighbor(address~, mac~, ..)) =>
        table_field(address) && table_field(mac)
      _ => false
    }
    guard valid else { fail("invalid network observation") }
  }
}

///|
pub fn NetworkTableSnapshot::encode(
  self : NetworkTableSnapshot,
) -> String raise {
  self.validate()
  let body = @json.to_json(self).stringify()
  guard @utf8.encode(body).length() <= 1048576 else {
    fail("network table exceeds response budget")
  }
  body
}

///|
pub fn NetworkTableSnapshot::decode(
  table : NetworkTable,
  body : String,
) -> NetworkTableSnapshot raise {
  let snapshot : NetworkTableSnapshot = @json.from_json(
    @json.parse(body, reject_duplicate_keys=true),
  )
  guard snapshot.table == table else { fail("wrong network table") }
  snapshot.validate()
  snapshot
}
