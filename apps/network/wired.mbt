///|
async fn publish(settings : @model.Settings, deadline : Int32) -> Unit {
  @fs.write_text(
    "/run/active.tmp",
    deadline.to_string() + "\n" + settings.encode(),
  )
  @fs.rename("/run/active.tmp", "/run/active")
}

///|
async fn activate(wan : String, lan : String, s : @model.Settings) -> Unit {
  guard s.problem() is None else { fail("invalid settings") }
  for file in ["/run/nginx.pid", "/run/dns.pid"] {
    if @fs.exists(file) {
      let pid = @fs.read_text(file).trim().to_owned()
      // A previous startup may have failed before daemonizing.
      if pid.iter().all(c => c.is_ascii_digit()) && @fs.exists("/proc/" + pid) {
        busy(["kill", pid])
      }
    }
  }
  @async.sleep(200)
  @fs.write_text("/proc/sys/net/ipv4/ip_forward", "0\n")
  for dev in [wan, lan] {
    busy(["ip", "addr", "flush", "dev", dev])
  }
  address(wan, s.wan + "/24")
  address(lan, s.lan + "/24")
  busy(["ip", "route", "replace", "default", "via", s.gateway])
  let subnet = s.lan.split(".").to_array()[2]
  let deny = if s.allow_http {
    ""
  } else {
    "iifname \"" + lan + "\" tcp dport 80 reject"
  }
  let rules =
    $|flush ruleset
    $|table ip router {
    $| chain input {
    $|  type filter hook input priority 0; policy drop;
    $|  iifname "lo" accept
    $|  ct state established,related accept
    $|  iifname "\{lan}" udp dport { 53, 67 } accept
    $|  iifname "wlan0" tcp dport 443 reject
    $|  iifname "wlan0" udp dport { 53, 67 } accept
    $|  iifname "wlan0" ip daddr 10.43.0.1 tcp dport 53 accept
    $|  iifname "\{lan}" ip protocol icmp accept
    $|  iifname "\{lan}" ip daddr \{s.lan} tcp dport { 53, 443 } accept
    $| }
    $| chain forward {
    $|  type filter hook forward priority 0; policy drop;
    $|  iifname "wlan0" oifname "\{wan}" ip saddr 10.43.0.0/24 ip daddr 192.0.2.1 tcp dport 80 accept
    $|  iifname "\{wan}" oifname "wlan0" ct state established,related accept
    $|  \{deny}
    $|  iifname "\{lan}" oifname "\{wan}" ip saddr 10.42.\{subnet}.0/24 accept
    $|  iifname "\{wan}" oifname "\{lan}" ct state established,related accept
    $| }
    $| chain postrouting {
    $|  type nat hook postrouting priority 100;
    $|  oifname "\{wan}" ip saddr 10.43.0.0/24 masquerade
    $|  oifname "\{wan}" ip saddr 10.42.\{subnet}.0/24 masquerade
    $| }
    $|}
  @fs.write_text("/rules", rules + "\n")
  @process.run("/usr/sbin/nft", ["-f", "/rules"], accepted_exit_code=c => c == 0)
  |> ignore
  @fs.write_text("/proc/sys/net/ipv4/ip_forward", "1\n")
  @process.run(
    "/usr/sbin/dnsmasq",
    [
      "-C",
      "/dev/null",
      "--no-resolv",
      "--no-hosts",
      "--interface=" + lan,
      "--bind-interfaces",
      "--user=nobody",
      "--group=nobody",
      "--host-record=origin.test,192.0.2.1",
      "--local=/test/",
      "--dhcp-range=\{s.first},\{s.last},1h",
      "--dhcp-leasefile=/run/leases",
      "--pid-file=/run/dns.pid",
      "--log-facility=-",
    ],
    accepted_exit_code=c => c == 0,
  )
  |> ignore
  @fs.write_text(
    "/run/admin.conf",
    @fs.read_text("/etc/admin.conf").replace(old="10.42.0.1", new=s.lan),
  )
  @process.run("/usr/sbin/nginx", ["-e", "stderr", "-c", "/run/admin.conf"], accepted_exit_code=c => {
    c == 0
  })
  |> ignore
  @fs.write_text("/run/ports", "\{wan} \{s.wan}/24 \{lan} \{s.lan}/24")
}
