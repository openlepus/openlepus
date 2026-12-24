///|
async fn station_socket(dev : String) -> @dhcpclient.Transport {
  let raw = @fs.read_text("/sys/class/net/" + dev + "/address")
    .trim()
    .to_owned()
  @dhcpclient.Transport::station(
    dev,
    @hex.decode(raw.replace_all(old=":", new="")),
  )
}

///|
async fn exchange(
  t : @dhcpclient.Transport,
  xid : UInt32,
  phase : @dhcp.ClientWirePhase,
  server~ : UInt32? = None,
  hostname~ : Bytes = b"",
  seconds? : UInt32,
  wait~ : Int32 = 1000,
) -> @dhcp.ClientReply? {
  let current = match phase {
    ClientRenew(ip) | ClientRebind(ip) => Some(ip)
    _ => None
  }
  t.send(
    xid,
    phase,
    if phase is ClientRenew(_) {
      server
    } else {
      None
    },
    hostname~,
    lease_seconds?=seconds,
  )
  let until = @async.now() + wait.to_int64()
  while @async.now() < until {
    if t.receive(current~) is Some(reply) &&
      @dhcp.client_reply_matches(reply, xid, t.mac, server) {
      match (phase, reply.kind) {
        (ClientDiscover, Offer) => return Some(reply)
        (ClientDiscover, _) => ()
        (_, Ack) => return Some(reply)
        (_, Nak) => fail("station lease rejected")
        _ => ()
      }
    }
    @async.sleep(10)
  }
  None
}

///|
async fn acquire_lease(
  t : @dhcpclient.Transport,
  hostname~ : Bytes = b"",
  seconds? : UInt32,
) -> @dhcp.ClientReply {
  for _ in 0..<15 {
    let xid = wan_xid()
    if exchange(t, xid, ClientDiscover, hostname~, seconds?) is Some(offer) &&
      offer.address != 0U &&
      exchange(
        t,
        xid,
        ClientSelecting(offer.address, offer.server_id),
        server=Some(offer.server_id),
        hostname~,
        seconds?,
      )
      is Some(ack) {
      guard ack.address == offer.address else {
        fail("lease changed during selection")
      }
      return ack
    }
  }
  fail("no station lease")
}

///|
/// Keep the address until the last ACK expires, even when every reply after
/// T1 is lost. The host observes unicast, broadcast and deconfiguration.
async fn lifecycle() -> Unit {
  let t = station_socket("eth0")
  defer t.close()
  for ;; {
    let mut ack = acquire_lease(t, seconds=40U)
    let mut start = @async.now()
    bound("eth0", ack)
    lifecycle_event("bound")
    for ;; {
      guard ack.lease_seconds is Some(seconds) && seconds is (39U | 40U) else {
        fail("expected short lease")
      }
      let duration = seconds.to_int64()
      let t1 = ack.renewal_seconds.unwrap_or(seconds / 2U).to_int64()
      let t2 = ack.rebinding_seconds.unwrap_or(seconds * 7U / 8U).to_int64()
      guard t1 > 0L && t1 < t2 && t2 < duration else {
        fail("invalid lease timers")
      }
      let delay = start + t1 * 1000L - @async.now()
      if delay > 0L {
        @async.sleep(delay.to_int())
      }
      let xid = wan_xid()
      let expires = start + duration * 1000L
      let mut renewed = false
      while @async.now() < expires {
        let rebind = @async.now() >= start + t2 * 1000L
        let phase : @dhcp.ClientWirePhase = if rebind {
          ClientRebind(ack.address)
        } else {
          ClientRenew(ack.address)
        }
        if exchange(
            t,
            xid,
            phase,
            seconds=40U,
            server=Some(ack.server_id),
            wait=(expires - @async.now()).to_int().min(1000),
          )
          is Some(next) {
          guard next.address == ack.address else {
            fail("unexpected renewal address")
          }
          ack = next
          start = @async.now()
          lifecycle_event("renew")
          renewed = true
          break
        }
      }
      if !renewed {
        break
      }
    }
    peer_ip(["addr", "flush", "dev", "eth0"])
    peer_ip(["route", "flush", "dev", "eth0"])
    lifecycle_event("deconfig")
    @async.sleep(500)
  }
}
