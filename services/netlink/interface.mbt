///|
/// Resolve a name from a complete snapshot. A duplicate or missing name never
/// authorizes a write to a guessed interface index.
fn find_interface(events : Array[@route.Event], name : String) -> Int32 raise {
  let mut found : Int32? = None
  for event in events {
    if event is @route.LinkChanged(link, deleted=false) &&
      link.name == Some(name) {
      guard link.index > 0 && found is None else { fail("ambiguous interface") }
      found = Some(link.index)
    }
  }
  guard found is Some(index) else { fail("interface not found") }
  index
}

///|
fn link_is_up(
  events : Array[@route.Event],
  name : String,
  index : Int32,
) -> Bool {
  events.any(event => {
    match event {
      @route.LinkChanged(link, deleted=false) =>
        link.index == index &&
        link.name == Some(name) &&
        (link.flags & 1U) != 0U
      _ => false
    }
  })
}

///|
fn address_present(
  events : Array[@route.Event],
  index : Int32,
  address : @model.IPv4Interface,
) -> Bool {
  events.any(event => {
    match event {
      @route.AddressChanged(item, deleted=false) =>
        item.family == 2 &&
        item.index == index.reinterpret_as_uint() &&
        item.local_address == Some(address.address) &&
        item.prefix_length == address.prefix
      _ => false
    }
  })
}

///|
async fn apply(change : @core_netlink.Mutation, sequence : UInt32) -> Unit {
  match mutate(change, sequence) {
    Applied => ()
    Rejected(code) => fail("netlink mutation rejected (errno \{-code})")
    Pending => fail("netlink mutation returned without acknowledgement")
  }
}

///|
/// Bring up the named interface and confirm the same name and index afterwards.
pub async fn bring_up(name : String) -> Unit {
  let index = find_interface(dump(@route.Links, 10U), name)
  apply(@core_netlink.LinkUp(index), 11U)
  guard link_is_up(dump(@route.Links, 12U), name, index) else {
    fail("interface state could not be verified")
  }
}

///|
/// Add one validated IPv4 address, enable the interface and verify both.
/// Failures can follow a partially applied change; callers own reconciliation.
pub async fn configure_ipv4(
  name : String,
  address : @model.IPv4Interface,
) -> Unit {
  let bytes = address.bytes()
  let index = find_interface(dump(@route.Links, 20U), name)
  apply(@core_netlink.AddAddress(index, bytes, address.prefix), 21U)
  apply(@core_netlink.LinkUp(index), 22U)
  guard link_is_up(dump(@route.Links, 23U), name, index) &&
    address_present(dump(@route.Addresses, 24U), index, address) else {
    fail("interface address could not be verified")
  }
}

///|
fn has_address(
  events : Array[@route.Event],
  index : Int32,
  address : Bytes,
) -> Bool {
  events.any(event => {
    event is @route.LinkChanged(link, deleted=false) &&
    link.index == index &&
    link.attributes.any(attr => attr.kind() == 1 && attr.payload == address)
  })
}

///|
/// Assign before enabling any port. On controller restart an already
/// matching address needs no write or carrier transition.
pub async fn ensure_local_mac(name : String, address : Bytes) -> Unit {
  let before = dump(@route.Links, 30U)
  let index = find_interface(before, name)
  if has_address(before, index, address) {
    return
  }
  guard !link_is_up(before, name, index) else {
    fail("active interface identity mismatch")
  }
  apply(@core_netlink.SetLocalMac(index, address), 31U)
  let after = dump(@route.Links, 32U)
  guard find_interface(after, name) == index &&
    has_address(after, index, address) else {
    fail("interface identity could not be verified")
  }
}
