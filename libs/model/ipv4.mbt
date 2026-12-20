///|
/// The board maps these roles to physical ports independently of addressing.
#derive(Eq, Debug)
pub(all) enum InterfaceRole {
  Wan
  Lan
}

///|
/// A host address and its prefix length, as entered by the operator.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct IPv4Interface {
  address : String
  prefix : Int32
}

///|
/// Keep the host bits for Linux interface configuration and live readings.
///
/// ```mbt check
/// test {
///   let lan = @model.Settings::initial().port(Lan)
///   assert_eq(lan.cidr(), "10.42.0.1/24")
///   assert_eq(lan.network(), "10.42.0.0/24")
///   assert_eq(lan.netmask(), "255.255.255.0")
/// }
/// ```
pub fn IPv4Interface::cidr(self : IPv4Interface) -> String {
  "\{self.address}/\{self.prefix}"
}

///|
/// Network byte order makes numeric comparisons work across octet boundaries.
/// Refuse ambiguous octets and non-unicast addresses before interpolation.
fn octets(text : String) -> UInt32? {
  guard text.length() <= 15 else { return None }
  let parts = text.split(".").to_array()
  guard parts.length() == 4 else { return None }
  let mut value = 0U
  for word in parts {
    guard !word.is_empty() &&
      word.length() <= 3 &&
      word.iter().all(c => c.is_ascii_digit()) else {
      return None
    }
    let n = @string.parse_uint(word, radix=10) catch { _ => return None }
    guard n <= 255U && n.to_string() == word.to_owned() else { return None }
    value = (value << 8) | n
  }
  Some(value)
}

///|
fn ipv4(text : String) -> UInt32? {
  guard octets(text) is Some(value) else { return None }
  let first = value >> 24
  guard first > 0U && first != 127U && first < 224U else { return None }
  Some(value)
}

///|
/// Parse canonical dotted IPv4 bytes without inferring an interface prefix.
pub fn ipv4_bytes(text : String) -> Bytes? {
  guard octets(text) is Some(value) else { return None }
  Some(
    Bytes::from_array([
      (value >> 24).to_byte(),
      (value >> 16).to_byte(),
      (value >> 8).to_byte(),
      value.to_byte(),
    ]),
  )
}

///|
/// Convert a DHCP subnet mask without accepting noncontiguous one bits.
///
/// ```mbt check
/// test {
///   let wan = @model.IPv4Interface::from_mask("192.0.2.40", "255.255.255.128")
///   assert_eq(wan.map(ip => ip.cidr()), Some("192.0.2.40/25"))
/// }
/// ```
pub fn IPv4Interface::from_mask(
  address : String,
  mask : String,
) -> IPv4Interface? {
  guard octets(mask) is Some(bits) else { return None }
  let port : IPv4Interface = { address, prefix: bits.popcnt(), }
  guard port.subnet() is Some(subnet) && subnet.mask == bits else {
    return None
  }
  Some(port)
}

///|
fn dotted(value : UInt32) -> String {
  [
    for shift in [24, 16, 8, 0] => ((value >> shift) & 255U).to_string()
  ].join(".")
}

///|
priv struct Subnet {
  host : UInt32
  mask : UInt32
  network : UInt32
  broadcast : UInt32
}

///|
fn Subnet::contains(self : Subnet, ip : UInt32) -> Bool {
  self.network <= ip && ip <= self.broadcast
}

///|
fn Subnet::usable(self : Subnet, ip : UInt32) -> Bool {
  self.network < ip && ip < self.broadcast
}

///|
fn Subnet::overlaps(self : Subnet, other : Subnet) -> Bool {
  self.network <= other.broadcast && other.network <= self.broadcast
}

///|
fn IPv4Interface::subnet(self : IPv4Interface) -> Subnet? {
  guard self.prefix is (1..<=30) && ipv4(self.address) is Some(host) else {
    return None
  }
  let mask = 0xffffffffU << (32 - self.prefix)
  let network = host & mask
  let broadcast = host | mask.lnot()
  let subnet = { host, mask, network, broadcast, }
  // No connected route or pool may cross into 0/8, loopback or multicast.
  guard subnet.usable(host) &&
    network >= 0x01000000U &&
    !subnet.contains(0x7f000000U) &&
    broadcast < 0xe0000000U else {
    return None
  }
  Some(subnet)
}

///|
/// Canonical prefix for routing and source matching, with all host bits zero.
pub fn IPv4Interface::network(self : IPv4Interface) -> String raise {
  guard self.subnet() is Some(subnet) else { fail("invalid IPv4 interface") }
  "\{dotted(subnet.network)}/\{self.prefix}"
}

///|
/// Validated host address in network byte order for platform adapters.
pub fn IPv4Interface::bytes(self : IPv4Interface) -> Bytes raise {
  guard self.subnet() is Some(_) && octets(self.address) is Some(value) else {
    fail("invalid IPv4 interface")
  }
  Bytes::from_array([
    (value >> 24).to_byte(),
    (value >> 16).to_byte(),
    (value >> 8).to_byte(),
    value.to_byte(),
  ])
}

///|
/// Dotted mask for the DHCP range and subnet mask option.
pub fn IPv4Interface::netmask(self : IPv4Interface) -> String raise {
  guard self.subnet() is Some(subnet) else { fail("invalid IPv4 interface") }
  dotted(subnet.mask)
}
