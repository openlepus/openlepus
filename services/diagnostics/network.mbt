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
  let query : @model.NetworkTable = match kind {
    "link" => Links
    "addr" => Addresses
    "route" => Routes
    "neigh" => Neighbors
    _ => fail("invalid network view")
  }
  for row in @netlink.observe_table(query).rows {
    match row {
      Link(index~, name~, mtu~, flags~, mac~) =>
        println(
          "index=\{index} name=\{safe(name)} mtu=\{mtu.map(n => n.to_string()).unwrap_or("-")} flags=\{flags} mac=\{safe(mac)}",
        )
      Address(index~, family~, address~, prefix~, scope~) =>
        println(
          "index=\{index} family=\{family} address=\{safe(address)}/\{prefix} scope=\{scope}",
        )
      Route(family~, destination~, prefix~, gateway~, output~, table~, kind~) =>
        println(
          "family=\{family} destination=\{safe(destination)}/\{prefix} gateway=\{safe(gateway)} interface=\{output.map(n => n.to_string()).unwrap_or("-")} table=\{table} type=\{kind}",
        )
      Neighbor(family~, address~, index~, mac~, state~) =>
        println(
          "family=\{family} address=\{safe(address)} interface=\{index} mac=\{safe(mac)} state=\{state}",
        )
    }
  }
}
