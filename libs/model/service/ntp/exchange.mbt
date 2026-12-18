///|
/// The four-timestamp exchange from RFC 5905 section 8. offset estimates
/// the local clock error; delay is the round trip minus server residence.
#derive(Eq, Debug)
pub(all) struct Measurement {
  offset_ns : Int64
  delay_ns : Int64
}

///|
pub fn measure(
  client_send : Timestamp,
  server_receive : Timestamp,
  server_transmit : Timestamp,
  client_receive : Timestamp,
) -> Measurement? {
  let t1 = client_send.unix_nanoseconds()
  let t2 = server_receive.unix_nanoseconds()
  let t3 = server_transmit.unix_nanoseconds()
  let t4 = client_receive.unix_nanoseconds()
  guard t1 > 0L && t2 > 0L && t3 > 0L && t4 >= t1 && t3 >= t2 else {
    return None
  }
  let delay = (t4 - t1) - (t3 - t2)
  guard delay >= 0L && delay <= 60000000000L else { return None }
  let offset = ((t2 - t1) + (t3 - t4)) / 2L
  Some({ offset_ns: offset, delay_ns: delay, })
}

///|
/// A client request as bytes plus the timestamp needed to match the reply.
pub fn client_request(now : Timestamp) -> (Bytes, Timestamp) {
  (request(now).encode(), now)
}
