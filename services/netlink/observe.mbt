///|
pub async fn observe_table(
  table : @model.NetworkTable,
) -> @model.NetworkTableSnapshot {
  let kind : @route.ObjectKind = match table {
    Links => Links
    Addresses => Addresses
    Routes => Routes
    Neighbors => Neighbors
  }
  let rows : Array[@model.NetworkRow] = []
  for event in dump(kind, 1U) {
    let row : @model.NetworkRow = match (table, event) {
      (Links, LinkChanged(link, deleted=false)) =>
        Link(
          index=link.index,
          name=link.name,
          mtu=link.mtu,
          flags=link.flags,
          mac=link.address,
        )
      (Addresses, AddressChanged(addr, deleted=false)) =>
        Address(
          index=addr.index,
          family=addr.family,
          address=if addr.local_address is Some(_) {
            addr.local_address
          } else {
            addr.address
          },
          prefix=addr.prefix_length,
          scope=addr.scope,
        )
      (Routes, RouteChanged(route, deleted=false)) =>
        Route(
          family=route.family,
          destination=route.destination,
          prefix=route.destination_prefix,
          gateway=route.gateway,
          output=route.output_interface,
          table=route.table,
          kind=route.route_type,
        )
      (Neighbors, NeighborChanged(peer, deleted=false)) =>
        Neighbor(
          family=peer.family,
          address=peer.destination,
          index=peer.index,
          mac=peer.lladdr,
          state=peer.state,
        )
      _ => fail("unexpected network observation")
    }
    rows.push(row)
  }
  { table, rows, }
}
