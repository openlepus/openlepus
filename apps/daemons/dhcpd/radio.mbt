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
