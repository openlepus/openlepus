///|
async fn activate(wan : String, lan : String, s : @model.Settings) -> Unit {
  guard s.problem() is None else { fail("invalid settings") }
  Daemon::Proxy.stop()
  Daemon::LanDns.stop()
  @fs.write_text(IP_FORWARD, "0\n")
  for dev in [wan, lan] {
    busy(["ip", "addr", "flush", "dev", dev])
  }
  address(wan, s.wan + "/24")
  address(lan, s.lan + "/24")
  busy(["ip", "route", "replace", "default", "via", s.gateway])
  enable_forwarding(wan, lan, s)
  start_lan_dns(lan, s)
  start_proxy(s)
}

///|
async fn start_proxy(s : @model.Settings) -> Unit {
  @fs.write_text("/run/admin-listen.conf", "listen \{s.lan}:443 ssl;\n")
  @process.run("/usr/sbin/nginx", ["-e", "stderr", "-c", "/etc/admin.conf"], accepted_exit_code=c => {
    c == 0
  })
  |> ignore
}
