///|
/// Select the allocation authority from the controller's complete launch
/// contract. A bridge serving the LAN keeps the same authority and files
/// regardless of which port received a request.
priv struct Authority {
  scope : @dhcp.Scope
  service : String
  leases : String
  archive : String
  magic : Bytes
  capacity : Int32
}

///|
let lan : Authority = {
  scope: Lan,
  service: "dhcp",
  leases: "leases",
  archive: "dhcp-lan",
  magic: b"OL-DHCP1",
  capacity: 4096,
}

///|
/// The lab has one fixed pool of 61 addresses. Bound both the live table
/// and its durable records independently of the much larger LAN table.
let radio : Authority = {
  scope: Radio,
  service: "wlan-dhcp",
  leases: "wlan.leases",
  archive: "dhcp-radio",
  magic: b"OL-WLAN1",
  capacity: 61,
}

///|
fn Authority::store(self : Authority) -> @dhcp.Store {
  @dhcp.Store::new(self.scope, self.capacity, guard_second=true).unwrap()
}
