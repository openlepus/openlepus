///|
const IP_FORWARD = "/proc/sys/net/ipv4/ip_forward"

///|
/// Both observations must succeed before either resource may be repaired.
priv struct Forwarding {
  policy : Bool
  enabled : Bool
}

///|
async fn Wired::forwarding(self : Wired, s : @model.Settings) -> Forwarding {
  let policy = self.rules(s).installed()
  let enabled = match @fs.read_text(IP_FORWARD).trim() {
    "1" => true
    "0" => false
    _ => fail("unknown forwarding switch")
  }
  { policy, enabled, }
}

///|
async fn Wired::forwarding_status(
  self : Wired,
  s : @model.Settings,
) -> @model.Condition {
  let observed = self.forwarding(s)
  if observed.policy && observed.enabled {
    Ready
  } else {
    Drifted
  }
}

///|
priv struct RadioRules {
  input : Array[@netlink.PacketRule]
  forward : Array[@netlink.PacketRule]
  nat : Array[@netlink.PacketRule]
}

///|
fn lab_radio_rules(wan : String) -> RadioRules {
  {
    input: [
      { matches: [Ingress("wlan0"), Tcp(443)], decision: Reject, },
      { matches: [Ingress("wlan0"), Udp(67)], decision: Accept, },
      {
        matches: [Ingress("wlan0"), Destination(lab_wireless.address), Udp(53)],
        decision: Accept,
      },
      {
        matches: [Ingress("wlan0"), Destination(lab_wireless.address), Tcp(53)],
        decision: Accept,
      },
    ],
    forward: [
      {
        matches: [
          Ingress("wlan0"),
          Egress(wan),
          Source(lab_wireless),
          Destination("192.0.2.1"),
          Tcp(80),
        ],
        decision: Accept,
      },
      {
        matches: [Ingress(wan), Egress("wlan0"), EstablishedOrRelated],
        decision: Accept,
      },
    ],
    nat: [
      { matches: [Egress(wan), Source(lab_wireless)], decision: Masquerade, },
    ],
  }
}

///|
fn Wired::rules(
  self : Wired,
  s : @model.Settings,
  mdns~ : Bool = @env.get_env_var("OPENLEPUS_MDNS") == Some("router"),
) -> @netlink.Policy {
  let { wan, lan, fixture, .. } = self
  let radio : RadioRules = match fixture {
    Some(lab) if lab.wireless_subnet is Some(_) => (lab.radio_rules)(wan)
    _ => { input: [], forward: [], nat: [], }
  }
  let subnet = s.port(Lan)
  let input : Array[@netlink.PacketRule] = [
    { matches: [Ingress("lo")], decision: Accept, },
    { matches: [EstablishedOrRelated], decision: Accept, },
  ]
  if s.wan_mode == Dhcp {
    input.push({
      matches: [Ingress(wan), UdpSource(67), Udp(68)],
      decision: Accept,
    })
  }
  if mdns && @ports.r3_pair(wan, lan) {
    for target in ["224.0.0.251", s.lan] {
      input.push({
        matches: [Ingress(lan), Source(subnet), Destination(target), Udp(5353)],
        decision: Accept,
      })
    }
  }
  input.append(
    [
      { matches: [Ingress(lan), Udp(67)], decision: Accept, },
      {
        matches: [Ingress(lan), Destination(s.lan), Udp(53)],
        decision: Accept,
      },
      ..radio.input,
      { matches: [Ingress(lan), Icmp], decision: Accept, },
      {
        matches: [Ingress(lan), Destination(s.lan), Tcp(53)],
        decision: Accept,
      },
      {
        matches: [Ingress(lan), Destination(s.lan), Tcp(443)],
        decision: Accept,
      },
    ],
  )
  let forward = radio.forward
  if !s.allow_http {
    forward.push({ matches: [Ingress(lan), Tcp(80)], decision: Reject, })
  }
  forward.append([
    { matches: [Ingress(lan), Egress(wan), Source(subnet)], decision: Accept, },
    {
      matches: [Ingress(wan), Egress(lan), EstablishedOrRelated],
      decision: Accept,
    },
  ])
  Router(
    input~,
    forward~,
    nat=[
      ..radio.nat,
      { matches: [Egress(wan), Source(subnet)], decision: Masquerade, },
    ],
  )
}

///|
async fn Wired::install_policy(self : Wired, s : @model.Settings) -> Unit {
  self.rules(s).install()
}

///|
async fn Wired::enable_forwarding(self : Wired, s : @model.Settings) -> Unit {
  let observed = self.forwarding(s)
  if !observed.policy {
    self.install_policy(s)
  }
  if !observed.enabled {
    self.activate_forwarding(s)
  }
}

///|
async fn Wired::activate_forwarding(self : Wired, s : @model.Settings) -> Unit {
  @fs.write_text(IP_FORWARD, "1\n")
  guard self.forwarding_status(s) == Ready else {
    fail("forwarding did not take effect")
  }
}
