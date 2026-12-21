///|
/// A configured Ethernet address and its one LAN pool address.
/// A reservation does not establish a lease or replace the client ID.
#derive(Eq, Debug)
pub(all) struct Reservation {
  chaddr : Bytes
  address : UInt32
}

///|
/// Check the policy independently of the table. During rollback, an
/// earlier grant can temporarily occupy an otherwise valid reservation.
fn Pool::valid_reservations(
  self : Pool,
  scope : Scope,
  rows : Array[Reservation],
) -> Bool {
  guard rows.length() <= 32 && (rows.is_empty() || scope == Lan) else {
    return false
  }
  for i, row in rows {
    guard self.contains(row.address) && valid_client(row.chaddr, None, None) else {
      return false
    }
    for j in 0..<i {
      if rows[j].chaddr == row.chaddr || rows[j].address == row.address {
        return false
      }
    }
  }
  true
}

///|
fn Engine::reservation(self : Engine, chaddr : Bytes) -> UInt32? {
  for row in self.reservations {
    if row.chaddr == chaddr {
      return Some(row.address)
    }
  }
  None
}

///|
fn Engine::reserved(self : Engine, address : UInt32) -> Bool {
  self.reservations.any(row => row.address == address)
}

///|
fn Engine::eligible(self : Engine, chaddr : Bytes, address : UInt32) -> Bool {
  match self.reservation(chaddr) {
    Some(fixed) => address == fixed
    None => !self.reserved(address)
  }
}

///|
/// A client identifier normally survives a hardware change. If either
/// interface or the old address is reserved, the new hardware cannot
/// inherit, release or decline the other interface's commitment. Offers
/// always belong to the current generation and obey its reservation map.
fn Engine::allows_hardware(self : Engine, key : Client, chaddr : Bytes) -> Bool {
  guard !self.reservations.is_empty() && key is Identifier(_) else {
    return true
  }
  for row in self.store.slots() {
    let changed = row.state is Assigned(previous, _, _) &&
      previous.chaddr != chaddr
    // A probe identifies its client for reservation checks only. It does
    // not authorize selection or renewal until the probe succeeds.
    let same_id = match row.state {
      Checking(p, _) => p.client == key
      _ => row.state.belongs_to(key)
    }
    match @state.protection(row.state, same_id, changed) {
      CheckInterfaces => {
        guard row.state is Assigned(lease, _, _) else { return false }
        if self.reserved(row.address) ||
          self.reservation(chaddr) is Some(_) ||
          self.reservation(lease.chaddr) is Some(_) {
          return false
        }
      }
      CheckTarget => if !self.eligible(chaddr, row.address) { return false }
      Unrestricted => ()
    }
  }
  true
}
