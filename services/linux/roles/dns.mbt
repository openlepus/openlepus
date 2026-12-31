///|
/// The binding is fixed for one DNS instance. Lease updates change the
/// installed upstreams independently of the source policy.
#derive(Eq, Debug)
pub(all) struct DnsPlan {
  subnet : @service.Subnet
  interface : String
  address : String
  lab : Bool
  resolver : @service.Resolver
  wan : String?
}

///|
pub fn dns_pidfile(subnet : @service.Subnet) -> String {
  match subnet {
    Lan => "/run/dns.pid"
    Radio => "/run/wlan.pid"
  }
}

///|
pub fn DnsPlan::arguments(self : DnsPlan) -> Array[String] {
  let source = match self.resolver {
    LocalOnly => "local"
    FromLease => "lease"
    Static(ip) => ip
  }
  [
    "--pid-file=" + dns_pidfile(self.subnet),
    self.interface,
    self.address,
    if self.lab {
      "lab"
    } else {
      "board"
    },
    source,
    self.wan.unwrap_or("-"),
  ]
}

///|
/// Startup and process identification must agree on the interface and
/// subnet. The worker separately validates its environment and endpoints.
pub fn DnsPlan::parse(
  fields : ArrayView[String],
  uplink : String?,
  virt~ : Bool,
) -> DnsPlan? {
  guard fields is [pid, dev, address, profile, source, wan] else { return None }
  let subnet : @service.Subnet = if pid == "--pid-file=" + dns_pidfile(Lan) &&
    @ports.dns_worker(wan, dev, profile, uplink, virt~) {
    Lan
  } else if pid == "--pid-file=" + dns_pidfile(Radio) &&
    dev == "wlan0" &&
    wan == "-" &&
    !@ports.r3_uplink(uplink) &&
    profile == "lab" &&
    source == "local" &&
    address == "10.43.0.1" {
    Radio
  } else {
    return None
  }
  let resolver : @service.Resolver = match source {
    "local" => LocalOnly
    "lease" => FromLease
    ip => Static(ip)
  }
  Some({
    subnet,
    interface: dev,
    address,
    lab: profile == "lab",
    resolver,
    wan: if wan == "-" {
      None
    } else {
      Some(wan)
    },
  })
}
