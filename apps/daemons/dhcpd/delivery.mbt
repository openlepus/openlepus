///|
priv enum Delivery {
  Sent
  Suppressed
  SendFailed
}

///|
/// A slow checkpoint can consume some or all of the lease. Check again
/// after constructing the entire datagram and link address. Allow one
/// re-encode if the advertised lifetime changed. Neither attempt repeats
/// the transition, writes storage or retries a failed transmission.
fn reply_once(
  pending : @dhcp.PendingReply,
  link : UInt32,
  clock : () -> UInt64 raise,
  cancelled : () -> Bool,
  send : (Bytes, Bytes) -> Bool,
) -> Delivery raise {
  guard !cancelled() else { return Suppressed }
  let mut now = clock()
  for attempt in 0..<2 {
    guard pending.encode(now) is Some(packet) &&
      ethernet_peer(link, packet.mac) is Some(peer) else {
      return Suppressed
    }
    now = clock()
    let stopped = cancelled()
    match
      @rules.dispatch(stopped, !stopped && packet.current(now), attempt == 0) {
      Suppress => return Suppressed
      Reencode => continue
      Send => return if send(peer, packet.ipv4) { Sent } else { SendFailed }
    }
  }
  Suppressed
}
