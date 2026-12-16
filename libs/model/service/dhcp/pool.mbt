///|
/// One directly attached link per store. A recovery store is volatile.
#derive(Eq, Debug)
pub(all) enum Scope {
  Lan
  Radio
  Rescue
}

///|
/// A finite inclusive range. IPv4 addresses are network-order numbers.
#derive(Eq, Debug)
pub(all) struct Pool {
  network : Network
  first : UInt32
  last : UInt32
  lease_seconds : UInt32
}

///|
fn unicast(ip : UInt32) -> Bool {
  let first = ip >> 24
  first > 0U && first != 127U && first < 224U
}

///|
fn Pool::on_link(self : Pool, address : UInt32) -> Bool {
  let { server_id, mask, .. } = self.network
  (address & mask) == (server_id & mask)
}

///|
fn Pool::host(self : Pool, address : UInt32) -> Bool {
  let mask = self.network.mask
  self.on_link(address) &&
  address != (address & mask) &&
  address != (address | mask.lnot())
}

///|
fn Pool::contains(self : Pool, address : UInt32) -> Bool {
  self.first <= address && address <= self.last
}

///|
fn Pool::infrastructure(self : Pool, address : UInt32) -> Bool {
  let { server_id, router, dns, .. } = self.network
  address == server_id || address == router || address == dns
}

///|
/// A worker may receive a configuration independently of the management
/// service. Check that every possible allocation is usable on this link.
fn Pool::valid(self : Pool, scope : Scope) -> Bool {
  let { server_id, mask, router, dns, } = self.network
  guard mask.popcnt() is (1..<=30) &&
    mask == 0xffffffffU << (32 - mask.popcnt()) &&
    unicast(server_id & mask) &&
    unicast(server_id | mask.lnot()) &&
    self.host(server_id) &&
    self.host(self.first) &&
    self.host(self.last) &&
    self.first <= self.last &&
    self.lease_seconds >= 8U &&
    self.lease_seconds < 0xffffffffU else {
    return false
  }
  if scope == Rescue && (router != 0U || (dns != 0U && dns != server_id)) {
    return false
  }
  !self.contains(server_id) &&
  (router == 0U || (self.host(router) && !self.contains(router))) &&
  (
    dns == 0U ||
    (
      unicast(dns) &&
      !self.contains(dns) &&
      (!self.on_link(dns) || self.host(dns))
    )
  )
}

///|
/// A configured lease is the maximum. Keep enough whole seconds to
/// distinguish renewal, rebinding and expiry even in a tiny test pool.
fn Pool::duration(self : Pool, requested : UInt32?) -> UInt32 {
  requested.unwrap_or(self.lease_seconds).clamp(min=8U, max=self.lease_seconds)
}
