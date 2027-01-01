///|
fn dhcp_ipv4(value : UInt32) -> String {
  [
    for shift in [24, 16, 8, 0] => ((value >> shift) & 255U).to_string()
  ].join(".")
}

///|
/// Keep the installed grant independent of the transport's lifetime.
/// Only the public link uses seconds. The controller retains the exact timers.
priv struct WanPlan {
  link : @model.Uplink
  deadlines : @dhcp.ClientDeadlines?
  alternate : String?
  ntp : Array[String]?
}

///|
fn WanPlan::initial(link : @model.Uplink) -> WanPlan {
  { link, deadlines: None, alternate: None, ntp: None, }
}

///|
fn WanPlan::lost(self : WanPlan) -> WanPlan {
  WanPlan::initial(self.link.lost())
}

///|
fn WanPlan::expired(self : WanPlan, now : UInt64) -> Bool {
  self.deadlines is Some(timers) && timers.expired(now)
}

///|
/// Validate the complete reply before changing any network resource.
fn WanPlan::from_grant(
  settings : @model.Settings,
  grant : @dhcp.ClientGrant,
  now : UInt64,
  wireless : @model.IPv4Interface?,
) -> WanPlan? {
  let reply = grant.reply
  guard !grant.deadlines.expired(now) &&
    reply.mask is Some(mask) &&
    @model.IPv4Interface::from_mask(dhcp_ipv4(grant.address), dhcp_ipv4(mask))
    is Some(port) &&
    reply.routers is Some([router, ..]) &&
    reply.resolvers is Some(resolvers) &&
    resolvers is [primary, ..] else {
    return None
  }
  let gateway = dhcp_ipv4(router)
  fn validate(resolver : String) -> @model.Uplink? {
    match grant.deadlines.expires_at {
      Some(ms) => {
        // The snapshot consumer also checks expiry in whole seconds.
        // Round up without overflowing, so it never reports an early loss.
        let seconds = ms / 1000UL + (if ms % 1000UL == 0UL { 0UL } else { 1UL })
        settings.lease(port, gateway~, resolver~, expires_at=seconds, wireless~)
      }
      None => settings.lease_indefinite(port, gateway~, resolver~, wireless~)
    }
  }
  guard validate(dhcp_ipv4(primary)) is Some(link) else { return None }
  let alternate = match resolvers.get(1) {
    Some(ip) if ip != primary =>
      validate(dhcp_ipv4(ip)).bind(other => other.resolver)
    _ => None
  }
  let ntp = reply.ntp.bind(values => {
    let addresses = values[:values.length().min(4)].to_owned().map(dhcp_ipv4)
    let set : @router.TimeSources = { revision: 1UL, addresses, }
    try {
      ignore(set.encode())
      Some(addresses)
    } catch {
      _ => None
    }
  })
  Some({ link, deadlines: Some(grant.deadlines), alternate, ntp, })
}
