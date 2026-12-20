///|
fn dhcp_ipv4(value : UInt32) -> String {
  [
    for shift in [24, 16, 8, 0] => ((value >> shift) & 255U).to_string()
  ].join(".")
}

///|
/// Interpret a complete reply as one candidate plan. The controller still
/// validates it against LAN and Wi-Fi before performing any network writes.
fn native_lease_event(grant : @dhcp.ClientGrant) -> LeaseEvent {
  let reply = grant.reply
  guard reply.mask is Some(mask) &&
    @model.IPv4Interface::from_mask(dhcp_ipv4(grant.address), dhcp_ipv4(mask))
    is Some(port) &&
    reply.routers is Some(routers) &&
    routers is [gateway, ..] &&
    reply.resolvers is Some(resolvers) &&
    resolvers is [resolver, ..] else {
    return Invalid
  }
  let alternate = resolvers.get(1).map(dhcp_ipv4)
  let ntp = reply.ntp.map(values => values.map(dhcp_ipv4).join(" "))
  let expires_at = grant.deadlines.expires_at.map(ms => ms / 1000UL)
  Ack(
    port,
    gateway=dhcp_ipv4(gateway),
    resolver=dhcp_ipv4(resolver),
    alternate~,
    expires_at~,
    ntp~,
  )
}
