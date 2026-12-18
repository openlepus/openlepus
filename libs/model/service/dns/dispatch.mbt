///|
/// Resolve one parsed message with the listener's current capabilities.
/// Only an external question with RD set can remain for the forwarder.
fn Parsed::resolve(
  self : Parsed,
  records : ArrayView[Record],
  tcp~ : Bool,
  recursive~ : Bool,
  leased? : LanNames,
) -> Parsed {
  guard self is Ask(q) else { return self }
  if q.answer_local(records, tcp~, recursive~, leased?) is Some(answer) {
    Respond(answer)
  } else if recursive && (q.flags & 0x0100) != 0 {
    self
  } else {
    Respond(q.error(5, recursive~))
  }
}

///|
/// Answer a message with static records only. Ignore non-queries and refuse
/// requests outside the configured names and local test zone.
///
/// ```mbt check
/// test {
///   let query = b"\x12\x34\x01\x00\x00\x01\x00\x00\x00\x00\x00\x00\x07example\x00\x00\x01\x00\x01"
///   assert_eq(@dns.local_reply(query[:], [], tcp=false).unwrap()[3], 5)
/// }
/// ```
pub fn local_reply(
  packet : BytesView,
  records : ArrayView[Record],
  tcp~ : Bool,
) -> Bytes? {
  guard parse(packet).resolve(records, tcp~, recursive=false) is Respond(reply) else {
    return None
  }
  Some(reply)
}

///|
/// A failed or expired lease source still has a version. A queued negative
/// answer must be reconsidered if an address becomes available.
pub(all) struct LeaseView {
  version : UInt64
  index : LanNames?
}

///|
/// Keep the question only while a dynamic LAN answer awaits delivery.
/// The queue never holds an old lease index.
pub(all) enum PendingReply {
  Fixed(Bytes)
  Leased(Bytes, Query, UInt64, tcp~ : Bool, recursive~ : Bool)
}

///|
pub(all) enum Dispatch {
  Drop
  Ready(PendingReply)
  Forward(Query)
}

///|
/// Dispatch before allocating an upstream ID or reading the upstream clock.
/// The listener can advertise recursion through a temporary WAN outage.
/// Count the question once here or in begin() for forwarded questions.
pub fn Forwarder::dispatch(
  self : Forwarder,
  request : Parsed,
  records : ArrayView[Record],
  tcp~ : Bool,
  recursive~ : Bool,
  leases? : LeaseView,
) -> Dispatch {
  let leased = leases.bind(view => view.index)
  match request.resolve(records, tcp~, recursive~, leased?) {
    Ignore => Drop
    Ask(q) => Forward(q)
    Respond(answer) => {
      guard request is Ask(q) else { return Ready(Fixed(answer)) }
      // Exclude the readiness transaction on both links.
      if !(q.qclass == 1 &&
        q.qtype == 16 &&
        q.name == b"\x05ready\x09openlepus\x04test\x00") {
        self.local_question(hit=get16(answer[:], 6) != 0)
      }
      if leases is Some(view) && q.is_lan() {
        Ready(Leased(answer, q, view.version, tcp~, recursive~))
      } else {
        Ready(Fixed(answer))
      }
    }
  }
}

///|
/// Recompute once against the latest LAN index after waiting for a writer.
/// Revalidation never forwards a question or increments its counters.
pub fn PendingReply::for_write(
  self : PendingReply,
  records : ArrayView[Record],
  leases? : LeaseView,
) -> Bytes? {
  match self {
    Fixed(reply) => Some(reply)
    Leased(reply, q, version, tcp~, recursive~) =>
      if leases is Some(view) && view.version == version {
        Some(reply)
      } else {
        let leased = leases.bind(view => view.index)
        q.answer_local(records, tcp~, recursive~, leased?)
      }
  }
}
