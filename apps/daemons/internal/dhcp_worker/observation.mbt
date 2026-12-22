///|
/// Opt-in lab observation only. Report at idle, never between receipt
/// and send. Bound both the counters and the number of serial records.
struct Observation {
  mut received : Int32
  mut suppressed : Int32
  mut send_failed : Int32
  mut sent : Int32
  mut previous : Int32
  mut reports : Int32
}

///|
pub fn observation() -> Observation {
  {
    received: 0,
    suppressed: 0,
    send_failed: 0,
    sent: 0,
    previous: -1,
    reports: 0,
  }
}

///|
pub fn Observation::record(self : Observation, result : Delivery) -> Unit {
  match result {
    Sent => self.sent = (self.sent + 1).min(65535)
    SendFailed => self.send_failed = (self.send_failed + 1).min(65535)
    Suppressed => self.suppressed = (self.suppressed + 1).min(65535)
  }
}

///|
pub fn Observation::sample(
  self : Observation,
  recv_error~ : Int32 = 0,
  unavailable~ : Int32 = 0,
) -> String? {
  if recv_error == 0 &&
    unavailable == 0 &&
    (self.previous == self.received || self.reports >= 8) {
    return None
  }
  self.reports += 1
  self.previous = self.received
  Some(
    "dhcp counts received=\{self.received} recv_error=\{recv_error} unavailable=\{unavailable}" +
    " suppressed=\{self.suppressed} send_failed=\{self.send_failed} sent=\{self.sent}\n",
  )
}

///|
pub async fn report(line : String?) -> Unit {
  if line is Some(text) {
    @stdio.stderr.write(@utf8.encode(text)) catch {
      err if @async.is_being_cancelled() => raise err
      _ => ()
    }
  }
}
