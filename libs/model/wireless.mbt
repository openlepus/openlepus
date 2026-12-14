///|
/// An empty password in a change request retains the previously confirmed one.
/// Keep secrets out of Debug, subscription frames and command line arguments.
#derive(ToJson, FromJson)
pub(all) struct WirelessSettings {
  enabled : Bool
  ssid : String
  password : String
}

///|
pub fn WirelessSettings::problem(self : WirelessSettings) -> String? {
  guard !self.ssid.trim().is_empty() &&
    @utf8.encode(self.ssid).length() <= 32 &&
    self.ssid.iter().all(c => c >= ' ' && c != '\u007f') else {
    return Some("ssid_invalid")
  }
  if self.password != "" {
    guard self.password.length() >= 8 &&
      self.password.length() <= 63 &&
      self.password
      .iter()
      .all(c => c >= ' ' && c <= '~' && c != '"' && c != '\\') else {
      return Some("password_invalid")
    }
  }
  None
}

///|
pub fn WirelessSettings::encode(self : WirelessSettings) -> String {
  @json.ToJson::to_json(self).stringify()
}

///|
pub fn WirelessSettings::decode(text : String) -> WirelessSettings raise {
  let data = @json.parse(text, reject_duplicate_keys=true)
  guard data is Object(fields) && fields.length() == 3 else {
    fail("invalid wireless fields")
  }
  @json.from_json(data)
}

///|
/// Public snapshot of the AP and authorized stations. Never include credentials.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct WirelessStatus {
  ssid : String
  enabled : Bool
  stations : Array[String]
  deadline : Int32
  notice : String
}

///|
pub fn WirelessStatus::encode(self : WirelessStatus) -> String {
  @json.ToJson::to_json(self).stringify()
}

///|
pub fn WirelessStatus::decode(text : String) -> WirelessStatus raise {
  @json.from_json(@json.parse(text))
}
