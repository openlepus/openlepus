///|
pub async fn active_settings() -> (Int32, @model.Settings) {
  decode_active(@fs.read_text(live.path(Active)))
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
fn decode_active(data : String) -> (Int32, @model.Settings) raise {
  guard data.split_once("\n") is Some((time, body)) else {
    fail("missing active settings")
  }
  let deadline = @string.parse_int(time, radix=10)
  guard deadline >= 0 else { fail("invalid settings deadline") }
  (deadline, @model.Settings::decode(body.to_owned()))
}
