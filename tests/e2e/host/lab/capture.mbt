///|
// Decode only protocol metadata. Never persist addresses, ephemeral
// ports, names, options or payload bytes from the mirrored packets.
fn packet_event(frame : Bytes, http_ports~ : Array[Int32] = []) -> String? {
  guard frame.length() >= 14 else { return None }
  match u16(frame, 12) {
    0x0806 if frame.length() >= 42 =>
      return match u16(frame, 20) {
        1 => Some("ARP request")
        2 => Some("ARP reply")
        _ => None
      }
    0x0800 => ()
    _ => return None
  }
  guard frame.length() >= 34 &&
    frame[14] >> 4 == 4 &&
    (u16(frame, 20) & 0x1fff) == 0 else {
    return None
  }
  let offset = 14 + (frame[14].to_int() & 15) * 4
  let end = 14 + u16(frame, 16)
  guard offset >= 34 && end <= frame.length() && offset + 8 <= end else {
    return None
  }
  let src = u16(frame, offset)
  let dst = u16(frame, offset + 2)
  match frame[23] {
    1 =>
      match frame[offset] {
        3 =>
          Some(
            if frame[offset + 1] == 3 {
              "ICMP port unreachable"
            } else {
              "ICMP unreachable"
            },
          )
        8 => Some("ICMP echo request")
        0 => Some("ICMP echo reply")
        _ => None
      }
    17 if u16(frame, offset + 4) == end - offset =>
      match (src, dst) {
        (68, 67) | (67, 68) => {
          let body = frame[offset + 8:end]
          guard body.length() >= 240 &&
            body.length() <= 4096 &&
            body[236:240] == b"\x63\x82\x53\x63"[:] else {
            return None
          }
          let opts = dhcp_options(body.to_owned()) catch { _ => return None }
          match opts.get(53) {
            Some([1]) => Some("DHCP Discover")
            Some([2]) => Some("DHCP Offer")
            Some([3]) => Some("DHCP Request")
            Some([5]) => Some("DHCP ACK")
            Some([6]) => Some("DHCP NAK")
            _ => Some("DHCP")
          }
        }
        (_, 53) => Some("DNS query")
        (53, _) => Some("DNS response")
        _ => Some("UDP")
      }
    6 if offset + 20 <= end => {
      let flags = frame[offset + 13].to_int()
      let kind = if (flags & 4) != 0 {
        "RST"
      } else if (flags & 18) == 18 {
        "SYN-ACK"
      } else if (flags & 2) != 0 {
        "SYN"
      } else if (flags & 1) != 0 {
        "FIN"
      } else if src == 80 &&
        flags == 0x10 &&
        offset + (frame[offset + 12].to_int() >> 4) * 4 == end {
        "ACK"
      } else {
        return None
      }
      let peer = match (src, dst) {
        (_, 443) => "to HTTPS"
        (443, _) => "from HTTPS"
        (_, 80) => "to HTTP"
        (80, _) => "from HTTP"
        (_, 53) => "to DNS"
        (53, _) => "from DNS"
        _ => "other"
      }
      let event = "TCP " + kind + " " + peer
      match (src, dst) {
        (80, port) | (port, 80) => {
          let slot = match http_ports.search(port) {
            Some(i) => i
            None => {
              if http_ports.length() >= 32 {
                return Some(event)
              }
              http_ports.push(port)
              http_ports.length() - 1
            }
          }
          Some(event + " peer=" + slot.to_string())
        }
        _ => Some(event)
      }
    }
    _ => None
  }
}

///|
#derive(ToJson)
priv struct NetworkTrace {
  guest : Int32
  link : String
  mut frames : Int32
  mut status : String
  events : Array[String]
}

///|
// QEMU filter-mirror prefixes each Ethernet frame with its network-order
// length. The receiver is bound before QEMU starts, even on a cold boot.
async fn mirror(
  group : @async.TaskGroup,
  trace : CaseTrace,
  guest : Int32,
  name : String,
  args : Array[String],
) -> Unit {
  let net : NetworkTrace = {
    guest,
    link: name,
    frames: 0,
    status: "unavailable",
    events: [],
  }
  trace.network.push(net)
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0")) catch {
    _ => return
  }
  let port = server.local_addr().port
  net.status = "listening"
  args.append([
    "-chardev",
    "socket,id=cap-\{name},host=127.0.0.1,port=\{port},server=off",
    "-object",
    "filter-mirror,id=mirror-\{name},netdev=\{name},outdev=cap-\{name}",
  ])
  group.spawn_bg(no_wait=true, () => {
    try {
      let conn = {
        defer server.close()
        server.accept()
      }
      defer conn.close()
      net.status = "connected"
      let http_ports = []
      for ;; {
        let header = conn.read_exactly(4)
        let size = u16(header, 2)
        guard u16(header, 0) == 0 && size > 0 else {
          net.status = "invalid frame"
          break
        }
        let frame = conn.read_exactly(size)
        net.frames += 1
        if packet_event(frame, http_ports~) is Some(event) {
          if net.events.length() == 24 {
            ignore(net.events.remove(0))
          }
          net.events.push("\{@async.now()-trace.start}ms \{event}")
        }
      }
    } catch {
      _ => if !@async.is_being_cancelled() { net.status = "closed" }
    }
  })
}

///|
pub async fn capture_network(
  group : @async.TaskGroup,
  args : Array[String],
) -> Array[String] {
  guard @env.get_env_var("OPENLEPUS_E2E_CAPTURE") == Some("1") &&
    @env.get_env_var("OPENLEPUS_TEST_LOG") != Some("off") else {
    return args
  }
  for (owner, trace) in active_traces {
    if physical_equal(owner, group) {
      let guest = trace.network.last().map(net => net.guest).unwrap_or(0) + 1
      let out = args.copy()
      for i in 1..<args.length() {
        if args[i - 1] == "-netdev" && trace.network.length() < 16 {
          for part in args[i].split(",") {
            if part.strip_prefix("id=") is Some(id) &&
              id is ("lan" | "wan" | "host" | "rescue") {
              mirror(group, trace, guest, id.to_owned(), out)
              break
            }
          }
        }
      }
      return out
    }
  }
  args
}
