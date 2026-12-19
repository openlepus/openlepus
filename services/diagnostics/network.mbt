///|
fn safe(value : String?) -> String {
  match value {
    None => "-"
    Some(text) =>
      String::from_iter(
        text.iter().map(c => if c < ' ' || c == '\u007f' { '?' } else { c }),
      )
  }
}

///|
async fn network(kind : String) -> Unit {
  let query = match kind {
    "link" => @route.Links
    "addr" => @route.Addresses
    "route" => @route.Routes
    "neigh" => @route.Neighbors
    _ => fail("invalid network view")
  }
  let events = @netlink.dump(query, 1U)
  for event in events {
    match event {
      @route.LinkChanged(link, deleted=false) =>
        println(
          "index=\{link.index} name=\{safe(link.name)} mtu=\{link.mtu.map(n => n.to_string()).unwrap_or("-")} flags=\{link.flags} mac=\{safe(link.address)}",
        )
      @route.AddressChanged(addr, deleted=false) =>
        println(
          "index=\{addr.index} family=\{addr.family} address=\{safe(if addr.local_address is Some(_) { addr.local_address } else { addr.address })}/\{addr.prefix_length} scope=\{addr.scope}",
        )
      @route.RouteChanged(route, deleted=false) =>
        println(
          "family=\{route.family} destination=\{safe(route.destination)}/\{route.destination_prefix} gateway=\{safe(route.gateway)} interface=\{route.output_interface.map(n => n.to_string()).unwrap_or("-")} table=\{route.table} type=\{route.route_type}",
        )
      @route.NeighborChanged(neighbor, deleted=false) =>
        println(
          "family=\{neighbor.family} address=\{safe(neighbor.destination)} interface=\{neighbor.index} mac=\{safe(neighbor.lladdr)} state=\{neighbor.state}",
        )
      _ => fail("unexpected network observation")
    }
  }
}
