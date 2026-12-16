///|
/// A reservation constrains address selection. A client still has
/// to acquire a lease and may supply its own DHCP client identifier.
#derive(Eq, Debug, ToJson)
pub(all) struct AddressReservation {
  mac : String
  address : String
}

///|
pub const MAX_RESERVATIONS = 32

///|
/// A fallback provider can honor or retire previously confirmed entries.
/// Only the native LAN service accepts new or modified reservations.
pub fn Settings::retains_reservations(
  self : Settings,
  previous : Settings,
) -> Bool {
  self.reservations.all(row => previous.reservations.contains(row))
}

///|
pub impl @json.FromJson for AddressReservation with fn from_json(data, path) {
  guard data is Object(fields) &&
    fields.length() == 2 &&
    fields is { "mac": String(mac), "address": String(address), .. } else {
    raise path.error("invalid reservation")
  }
  { mac: mac_address(mac).unwrap_or(mac), address, }
}

///|
fn check_reservations(
  entries : Array[AddressReservation],
  first : UInt32,
  last : UInt32,
) -> SettingsProblem? {
  guard entries.length() <= MAX_RESERVATIONS else {
    return Some(ReservationLimit)
  }
  let addresses : Map[UInt32, Unit] = Map([])
  let devices : Map[String, Unit] = Map([])
  for entry in entries {
    guard ipv4(entry.address) is Some(address) &&
      first <= address &&
      address <= last &&
      mac_address(entry.mac) is Some(mac) &&
      mac != "00:00:00:00:00:00" &&
      mac[1] is ('0' | '2' | '4' | '6' | '8' | 'a' | 'c' | 'e') else {
      return Some(ReservationInvalid)
    }
    if addresses.contains(address) || devices.contains(mac) {
      return Some(ReservationDuplicate)
    }
    addresses[address] = ()
    devices[mac] = ()
  }
  None
}

///|
/// The router cannot take a live address. A reservation can name an
/// existing binding of the same device. A confirmed reservation can
/// coexist with an earlier, unexpired trial lease after rollback.
pub fn Settings::protects(
  self : Settings,
  address : String,
  owner : String?,
  existing~ : Array[AddressReservation] = [],
) -> Bool {
  self.lan == address ||
  self.reservations.any(entry => {
    entry.address == address &&
    !existing.contains(entry) &&
    mac_address(entry.mac) != owner.map(s => s.to_lower())
  })
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum LeaseStorage {
  Loading
  Ready
  ReadOnly
  Invalid
  Failed
}

///|
/// Available excludes unused reservations and accounts for the store limit.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct PoolOccupancy {
  offered : Int32
  bound : Int32
  declined : Int32
  held : Int32
  available : Int32
  total : Int32
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct DhcpStatus {
  storage : LeaseStorage
  pool : PoolOccupancy?
}
