///|
/// Deadlines use the monotonic millisecond clock and are anchored to the
/// earliest transmission of the accepted DHCPREQUEST, not the ACK arrival.
/// None represents an infinite lease.
#derive(Eq, Debug)
pub(all) struct ClientDeadlines {
  renew_at : UInt64?
  rebind_at : UInt64?
  expires_at : UInt64?
}

///|
/// Check reply identity before acting on an OFFER, ACK or NAK. During
/// rebinding the caller passes None to allow a different DHCP server.
pub fn client_reply_matches(
  reply : ClientReply,
  xid : UInt32,
  mac : Bytes,
  server : UInt32?,
) -> Bool {
  guard valid_client(mac, None, None) &&
    reply.xid == xid &&
    reply.chaddr == mac &&
    (server is None || server == Some(reply.server_id)) else {
    return false
  }
  match reply.client_id {
    None => true
    Some(id) => id == b"\x01" + mac
  }
}

///|
/// Reject expired, inconsistent or unrepresentable grants. A missing T1/T2
/// uses the standard one-half and seven-eighths defaults, respectively.
pub fn client_deadlines(
  lease_seconds : UInt32,
  t1_seconds : UInt32?,
  t2_seconds : UInt32?,
  request_sent_at : UInt64,
  now : UInt64,
) -> ClientDeadlines? {
  guard now >= request_sent_at && lease_seconds != 0U else { return None }
  if lease_seconds == 0xffffffffU {
    // DHCP reserves all-one time values for infinity, including T1/T2.
    guard t1_seconds != Some(0xffffffffU) ||
      t2_seconds is None ||
      t2_seconds == Some(0xffffffffU) else {
      return None
    }
    let t1 = t1_seconds.bind(value => {
      if value == 0xffffffffU {
        None
      } else {
        Some(value.to_uint64() * 1000UL)
      }
    })
    let t2 = t2_seconds.bind(value => {
      if value == 0xffffffffU {
        None
      } else {
        Some(value.to_uint64() * 1000UL)
      }
    })
    guard (
        t1 is None ||
        (
          t1 is Some(value) &&
          value > 0UL &&
          request_sent_at <= 0xffffffffffffffffUL - value
        )
      ) &&
      (
        t2 is None ||
        (
          t2 is Some(value) &&
          value > 0UL &&
          request_sent_at <= 0xffffffffffffffffUL - value
        )
      ) &&
      (t1 is None || t2 is None || (t1 is Some(a) && t2 is Some(b) && a < b)) else {
      return None
    }
    return Some({
      renew_at: t1.map(value => request_sent_at + value),
      rebind_at: t2.map(value => request_sent_at + value),
      expires_at: None,
    })
  }
  let lease = lease_seconds.to_uint64() * 1000UL
  let t1 = match t1_seconds {
    Some(value) => value.to_uint64() * 1000UL
    None => lease / 2UL
  }
  let t2 = match t2_seconds {
    Some(value) => value.to_uint64() * 1000UL
    None => lease * 7UL / 8UL
  }
  guard t1 > 0UL &&
    t1 < t2 &&
    t2 < lease &&
    request_sent_at <= 0xffffffffffffffffUL - lease else {
    return None
  }
  let expires_at = request_sent_at + lease
  guard now < expires_at else { return None }
  Some({
    renew_at: Some(request_sent_at + t1),
    rebind_at: Some(request_sent_at + t2),
    expires_at: Some(expires_at),
  })
}
