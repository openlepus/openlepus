///|
/// Read the kernel directly, even while the controller is absent. Only
/// the static wired guest uses this fixture. Socket inodes distinguish
/// retaining listeners from quickly reopening the same ports.
fn wired_path() -> String {
  let pair = FixedArray::make(2, 0U)
  guard ipv4_snapshot(b"eth0\x00", pair, 2) == 2 &&
    pair[0] == 0x0a2a0001U &&
    pair[1] == 0xffffff00U &&
    ipv4_snapshot(b"eth1\x00", pair, 2) == 2 &&
    pair[0] == 0xc0000202U &&
    pair[1] == 0xffffff00U &&
    @proc.text("/proc/sys/net/ipv4/ip_forward", 32) == Some("1\n") &&
    @proc.text("/proc/net/route", 16384) is Some(routes) else {
    return "invalid ports or forwarding"
  }
  let entries = []
  for row in routes.split("\n") {
    guard row.split("\t").to_array()
      is [dev, dst, via, flags, _, _, metric, mask, ..] &&
      dev is ("eth0" | "eth1") else {
      continue
    }
    entries.push("\{dev}:\{dst}:\{via}:\{flags}:\{metric}:\{mask}")
  }
  // The two connected /24 routes and default via 192.0.2.1 in guest byte order.
  guard entries.length() == 3 &&
    entries.contains("eth0:00002A0A:00000000:0001:0:00FFFFFF") &&
    entries.contains("eth1:00000000:010200C0:0003:0:00000000") &&
    entries.contains("eth1:000200C0:00000000:0001:0:00FFFFFF") else {
    return "invalid routes=" + entries.join(",")
  }
  // Key by endpoint. Inode widths and procfs row order vary between boots.
  let sockets : Map[String, String] = Map([])
  for proto in ["tcp", "udp"] {
    guard @proc.text("/proc/net/" + proto, 65536) is Some(text) else {
      return "missing " + proto
    }
    for row in text.split("\n") {
      guard row.split(" ").filter(s => !s.is_empty()).to_array()
        is [_, bind, _, state, _, _, _, _, _, inode, ..] &&
        bind.split_once(":") is Some((_, port)) else {
        continue
      }
      match (proto, state, port) {
        ("tcp", "0A", "0035" | "01BB") | ("udp", "07", "0035" | "0043") => {
          let key = "\{proto}:\{bind}"
          guard !sockets.contains(key) &&
            (@string.parse_uint64(inode) catch { _ => 0UL }) > 0UL else {
            return "duplicate or invalid " + key
          }
          sockets[key] = inode.to_owned()
        }
        _ => ()
      }
    }
  }
  // DNS serves TCP and UDP, HTTPS uses TCP and DHCP binds wildcard UDP.
  guard sockets.length() == 4 &&
    sockets.get("tcp:01002A0A:0035") is Some(tcp) &&
    sockets.get("udp:01002A0A:0035") is Some(udp) &&
    sockets.get("tcp:01002A0A:01BB") is Some(https) &&
    sockets.get("udp:00000000:0043") is Some(dhcp) else {
    return "unexpected listeners"
  }
  "sockets=\{tcp},\{udp},\{https},\{dhcp}"
}
