///|
#derive(ToJson, FromJson)
priv struct Active {
  deadline : Int32
  trial_id : String?
  setup_lan : String?
  settings : @model.Settings
  uplink : @model.Uplink?
}

///|
async fn State::active(self : State) -> Active {
  decode_active(@fs.read_text(self.path(Active)))
}

///|
pub async fn active_settings() -> (Int32, @model.Settings) {
  let active = live.active()
  (active.deadline, active.settings)
}

///|
async fn State::radio(self : State) -> RadioRecord {
  @json.from_json(
    @json.parse(@fs.read_text(self.path(Wireless)), reject_duplicate_keys=true),
  )
}

///|
pub async fn wireless_status() -> @model.WirelessStatus {
  guard live.radio().status is Some(current) else {
    fail("no active wireless configuration")
  }
  current
}

///|
/// A confirmed absent radio is safe only while its inventory observation is
/// fresh. Missing, stale and malformed records never authorize an update.
async fn State::update_radio_ready(self : State, now : UInt64) -> Bool {
  let radio = self.radio() catch {
    err if @async.is_being_cancelled() => raise err
    _ => return false
  }
  match radio.status {
    Some(current) => current.deadline == 0
    None =>
      radio.observation.source == Inventory &&
      radio.observation.state == Absent &&
      !radio.observation.stations_known &&
      radio.observation.at <= now &&
      now - radio.observation.at < @model.EVIDENCE_LIFETIME_SECONDS
  }
}

///|
pub async fn update_radio_ready() -> Bool {
  live.update_radio_ready(@metrics.uptime_seconds())
}

///|
fn decode_active(data : String) -> Active raise {
  let record : Active = @json.from_json(
    @json.parse(data, reject_duplicate_keys=true),
  )
  guard (record.deadline == 0 && record.trial_id is None) ||
    (record.deadline > 0 && !record.trial_id.unwrap_or("").is_empty()) else {
    fail("invalid active trial")
  }
  record
}
