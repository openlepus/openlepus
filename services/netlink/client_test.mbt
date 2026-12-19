///|
async test "read-only kernel link dump includes loopback" {
  let events = @netlink.dump(@route.Links, 1729U)
  assert_true(
    events
    .iter()
    .any(event => {
      match event {
        @route.LinkChanged(link, deleted=false) => link.name == Some("lo")
        _ => false
      }
    }),
  )
}

///|
async test "kernel dumps include loopback address and bounded route types" {
  let addresses = @netlink.dump(@route.Addresses, 1730U)
  assert_true(
    addresses
    .iter()
    .any(event => {
      match event {
        @route.AddressChanged(address, deleted=false) =>
          address.local_address == Some("127.0.0.1") ||
          address.address == Some("127.0.0.1")
        _ => false
      }
    }),
  )
  let routes = @netlink.dump(@route.Routes, 1731U)
  assert_true(!routes.is_empty())
  assert_true(
    routes
    .iter()
    .all(event => {
      match event {
        @route.RouteChanged(_, deleted=false) => true
        _ => false
      }
    }),
  )
  let neighbors = @netlink.dump(@route.Neighbors, 1732U)
  assert_true(
    neighbors
    .iter()
    .all(event => {
      match event {
        @route.NeighborChanged(_, deleted=false) => true
        _ => false
      }
    }),
  )
}
