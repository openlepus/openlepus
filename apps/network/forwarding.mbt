///|
/// The virt router is the only writer of the IPv4 forwarding table.
const IP_FORWARD = "/proc/sys/net/ipv4/ip_forward"

///|
const FORWARDING_TABLE = "table ip router"

///|
/// Check the owned table and the forwarding switch. Failure to query netlink
/// is distinct from a successful listing in which our table is missing.
async fn forwarding_status() -> @model.Condition {
  let result = @process.run(
    "/usr/sbin/nft",
    ["list", "tables"],
    stdout=Collect,
    stderr=Collect,
  )
  guard result.exit_code == 0 else { return Unknown }
  if result
    .stdout_text()
    .split("\n")
    .any(line => line.trim() == FORWARDING_TABLE) &&
    @fs.read_text(IP_FORWARD).trim() == "1" {
    Ready
  } else {
    Drifted
  }
}

///|
priv struct RadioRules {
  input : String
  forward : String
  nat : String
}

///|
fn lab_radio_rules(wan : String) -> RadioRules raise {
  let subnet = lab_wireless.network()
  let input =
    $|iifname "wlan0" tcp dport 443 reject
    $|iifname "wlan0" udp dport 67 accept
    $|iifname "wlan0" ip daddr \{lab_wireless.address} udp dport 53 accept
    $|iifname "wlan0" ip daddr \{lab_wireless.address} tcp dport 53 accept
  let forward =
    $|iifname "wlan0" oifname "\{wan}" ip saddr \{subnet} ip daddr 192.0.2.1 tcp dport 80 accept
    $|iifname "\{wan}" oifname "wlan0" ct state established,related accept
  let nat =
    $|oifname "\{wan}" ip saddr \{subnet} masquerade
  { input, forward, nat, }
}

///|
fn Wired::rules(
  self : Wired,
  s : @model.Settings,
  ntp_lan~ : Bool = false,
) -> String raise {
  let { wan, lan, fixture, .. } = self
  let radio : RadioRules = match fixture {
    Some(lab) if lab.wireless_subnet is Some(_) => (lab.radio_rules)(wan)
    _ => { input: "", forward: "", nat: "", }
  }
  let subnet = s.port(Lan).network()
  let renewal = if s.wan_mode == Dhcp {
    "iifname \"\{wan}\" udp sport 67 udp dport 68 accept"
  } else {
    ""
  }
  let deny = if s.allow_http {
    ""
  } else {
    "iifname \"" + lan + "\" tcp dport 80 reject"
  }
  // The LAN time listener is only reachable when the image opts in. WAN
  // input stays dropped; the rule is scoped to the active LAN address.
  let ntp = if ntp_lan {
    "iifname \"" + lan + "\" ip daddr " + s.lan + " udp dport 123 accept"
  } else {
    ""
  }
  // A single nft transaction replaces only this controller's table.
  // "destroy" also accepts a missing table during initial activation.
  let rules =
    $|destroy \{FORWARDING_TABLE}
    $|\{FORWARDING_TABLE} {
    $| chain input {
    $|  type filter hook input priority 0; policy drop;
    $|  iifname "lo" accept
    $|  ct state established,related accept
    $|  \{renewal}
    $|  iifname "\{lan}" udp dport 67 accept
    $|  iifname "\{lan}" ip daddr \{s.lan} udp dport 53 accept
    $|  \{ntp}
    $|  \{radio.input}
    $|  iifname "\{lan}" ip protocol icmp accept
    $|  iifname "\{lan}" ip daddr \{s.lan} tcp dport { 53, 443 } accept
    $| }
    $| chain forward {
    $|  type filter hook forward priority 0; policy drop;
    $|  \{radio.forward}
    $|  \{deny}
    $|  iifname "\{lan}" oifname "\{wan}" ip saddr \{subnet} accept
    $|  iifname "\{wan}" oifname "\{lan}" ct state established,related accept
    $| }
    $| chain postrouting {
    $|  type nat hook postrouting priority 100;
    $|  \{radio.nat}
    $|  oifname "\{wan}" ip saddr \{subnet} masquerade
    $| }
    $|}
  rules + "\n"
}

///|
async fn Wired::install_policy(self : Wired, s : @model.Settings) -> Unit {
  let ntp_lan = @fs.exists("/etc/ntp-lan")
  @fs.write_text("/rules", self.rules(s, ntp_lan~))
  @process.run("/usr/sbin/nft", ["-f", "/rules"], accepted_exit_code=c => c == 0)
  |> ignore
}

///|
async fn Wired::enable_forwarding(self : Wired, s : @model.Settings) -> Unit {
  self.install_policy(s)
  @fs.write_text(IP_FORWARD, "1\n")
}
