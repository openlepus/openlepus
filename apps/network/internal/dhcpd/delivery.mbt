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
  request : @dhcp.Request,
  network : @dhcp.Network,
  link : UInt32,
  clock : () -> UInt64 raise,
  cancelled : () -> Bool,
  send : (Bytes, Bytes) -> Bool,
) -> Delivery raise {
  guard !cancelled() && pending.at(clock()) is Some(initial) else {
    return Suppressed
  }
  let mut reply = initial
  for _ in 0..<2 {
    let packet = @dhcp.encode(network, request, reply)
    guard packet.ipv4_reply(network.server_id) is Some(data) &&
      ethernet_peer(link, packet.mac) is Some(peer) else {
      return Suppressed
    }
    let now = clock()
    guard !cancelled() && pending.at(now) is Some(current) else {
      return Suppressed
    }
    if current == reply {
      return if send(peer, data) { Sent } else { SendFailed }
    }
    reply = current
  }
  Suppressed
}
