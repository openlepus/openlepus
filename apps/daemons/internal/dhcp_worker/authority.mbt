///|
/// Select the allocation authority from the controller's complete launch
/// contract. A bridge serving the LAN keeps the same authority and files
/// regardless of which port received a request.
pub(all) struct Authority {
  scope : @dhcp.Scope
  service : String
  leases : String
  archive : String
  magic : Bytes
  capacity : Int32
}

///|
pub let lan : Authority = {
  scope: Lan,
  service: "dhcp",
  leases: "leases",
  archive: "dhcp-lan",
  magic: b"OL-DHCP1",
  capacity: 4096,
}

///|
pub fn Authority::store(self : Authority) -> @dhcp.Store {
  @dhcp.Store::new(self.scope, self.capacity, guard_second=true).unwrap()
}
