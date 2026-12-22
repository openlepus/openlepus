///|
fn display_age(
  id : @ui.Element,
  age : @model.Freshness,
  source~ : @ui.Message? = None,
) -> Unit {
  let (state, message) : (String, @ui.Message) = match age {
    Fresh(0UL) => ("fresh", JustNow)
    Fresh(seconds) => ("fresh", RateSpan(seconds=seconds.to_string()))
    Stale(seconds) => ("expired", EvidenceStale(seconds=seconds.to_string()))
    Unknown => ("unknown", AgeUnknown)
  }
  attr(id, "data-state", state)
  localized(id, () => {
    if source is Some(label) {
      tr(label) + " · " + tr(message)
    } else {
      tr(message)
    }
  })
}

///|
#derive(Eq)
priv struct GatewayView {
  state : @model.UplinkState
  resolver : String?
  target : String
  result : @model.Reachability
  age : @model.Freshness
  controlled : Bool
}

///|
fn uplink_view(net : @model.NetworkSample, now : UInt64) -> @model.Uplink {
  net.uplink.unwrap_or_else(() => net.settings.initial_uplink()).at(now)
}

///|
fn gateway_view(net : @model.NetworkSample, now : UInt64) -> GatewayView {
  let link = uplink_view(net, now)
  let (result, age) = match (net.evidence, link.gateway) {
    (Some(evidence), Some(target)) => evidence.gateway(target, now)
    _ => (@model.Reachability::Unverified, @model.Freshness::Unknown)
  }
  {
    state: link.state,
    resolver: link.resolver,
    target: link.gateway.unwrap_or("—"),
    result,
    age,
    controlled: net.controller == Some(Current),
  }
}

///|
fn display_gateway(view : GatewayView) -> Unit {
  let (state, label) : (String, @ui.Message) = if !view.controlled ||
    view.age is Stale(_) {
    ("unknown", LastKnown)
  } else {
    match view.result {
      Reply => ("up", GatewayReply)
      NoReply => ("down", NoGatewayReply)
      Unverified => ("unknown", GatewayUnknown)
    }
  }
  set_label(Link(Wan), label)
  attr(Link(Wan), "data-state", state)
  set_label(WanSource, WanSource(view.state))
  text(WanResolver, view.resolver.unwrap_or("—"))
  text(GatewayTarget, view.target)
  display_age(GatewayWhen, view.age)
}

///|
#derive(Eq)
priv struct RadioView {
  source : @model.RadioSource?
  age : @model.Freshness
  state : @model.RadioState
  ssid : String?
  stations : Array[String]?
  controlled : Bool
}

///|
fn radio_view(net : @model.NetworkSample, now : UInt64) -> RadioView {
  let controlled = net.controller == Some(Current)
  let observation = net.evidence.bind(e => e.radio)
  let (state, age) = match net.evidence {
    Some(evidence) =>
      evidence.radio_state(net.controller, net.wireless_request, now)
    None => (@model.RadioState::Unknown, @model.Freshness::Unknown)
  }
  let stations = if state == Ready &&
    observation is Some({ stations_known: true, .. }) {
    net.wireless.map(s => s.stations)
  } else {
    None
  }
  {
    source: observation.map(r => r.source),
    age,
    state,
    ssid: net.wireless.map(s => s.ssid),
    stations,
    controlled,
  }
}

///|
/// A read-only summary needs no settings fields, command handlers or
/// maintenance subscription. Preserve the last trusted name during a gap.
fn bind_radio() -> Unit {
  let name : Ref[String?] = Ref(None)
  ignore(
    readings.timed(radio_view, view => {
      if view.controlled || name.val is None {
        name.val = view.ssid
        text(WifiName, view.ssid.unwrap_or(""))
      }
      let (state, label) : (String, @ui.Message) = if !view.controlled ||
        view.age is Stale(_) {
        ("unknown", LastKnown)
      } else {
        match view.state {
          Absent => ("absent", RadioAbsent)
          Disabled => ("disabled", Disabled)
          Ready => ("up", RadioReady)
          Unready => ("unready", RadioUnready)
          Unknown => ("unknown", WifiUnknown)
        }
      }
      set_label(WifiState, label)
      attr(WifiState, "data-state", state)
      let source : @ui.Message? = match view.source {
        Some(Inventory) => Some(Inventory)
        Some(AccessPoint) => Some(RadioSource)
        None => None
      }
      display_age(WifiWhen, view.age, source~)
      localized(WifiClients, () => {
        match (view.state, view.stations) {
          (Ready, Some([])) | (Disabled, _) => tr(NoClients)
          (Ready, Some(stations)) => tr(Associated) + stations.join(" · ")
          (Absent, _) => ""
          _ => tr(StationsUnknown)
        }
      })
    }),
  )
}

///|
#derive(Eq)
priv struct LeaseView {
  leases : Array[@model.Lease]
  epoch : UInt64?
  age : @model.Freshness
}

///|
/// The manager reads the lease file directly. A stopped network controller
/// cannot turn this table into an observation of current connections.
fn lease_view(net : @model.NetworkSample, now : UInt64) -> LeaseView {
  let epoch = net.evidence.bind(e => e.wired_dhcp_epoch)
  let age = match (net.evidence, epoch) {
    (Some(evidence), Some(_)) => evidence.freshness(evidence.sampled_at, now)
    _ => @model.Freshness::Unknown
  }
  { leases: net.leases, epoch, age, }
}

///|
fn lease_time(lease : @model.Lease, view : LeaseView) -> String {
  guard view.age is Fresh(elapsed) else { return tr(LeaseUnknown) }
  match lease.lifetime(view.epoch) {
    Remaining(seconds) if seconds > elapsed =>
      tr(TimeLeft(time=duration(seconds - elapsed)))
    Remaining(_) | Expired => tr(LeaseExpired)
    Unlimited => tr(LeaseUnlimited)
    Unknown => tr(LeaseUnknown)
  }
}
