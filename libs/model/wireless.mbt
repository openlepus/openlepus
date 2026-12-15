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
pub fn WirelessSettings::problem(self : WirelessSettings) -> SettingsProblem? {
  guard !self.ssid.trim().is_empty() &&
    @utf8.encode(self.ssid).length() <= 32 &&
    self.ssid.iter().all(c => c >= ' ' && c != '\u007f') else {
    return Some(SsidInvalid)
  }
  if self.password != "" {
    guard self.password.length() >= 8 &&
      self.password.length() <= 63 &&
      self.password
      .iter()
      .all(c => c >= ' ' && c <= '~' && c != '"' && c != '\\') else {
      return Some(PasswordInvalid)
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
/// The original subscription wire identifiers stay at this boundary.
#derive(Eq, Debug)
pub(all) enum WirelessNotice {
  Quiet
  Unready
  Restored
  Saved
  Reverted
  Unknown
}

///|
fn WirelessNotice::code(self : WirelessNotice) -> String {
  match self {
    Quiet => ""
    Unready => "wifi_unready"
    Restored => "wifi_restored"
    Saved => "wifi_saved"
    Reverted => "wifi_reverted"
    Unknown => "wifi_unknown"
  }
}

///|
pub impl @json.ToJson for WirelessNotice with fn to_json(self) {
  Json::string(self.code())
}

///|
pub impl @json.FromJson for WirelessNotice with fn from_json(json, path) {
  let name : String = @json.FromJson::from_json(json, path)
  for notice in [WirelessNotice::Quiet, Unready, Restored, Saved, Reverted] {
    if name == notice.code() {
      return notice
    }
  }
  Unknown
}

///|
/// Public snapshot of the AP and authorized stations. Never include credentials.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct WirelessStatus {
  ssid : String
  /// The active setting, independent of access point readiness.
  enabled : Bool
  /// Only meaningful when the current radio observation knows the list.
  stations : Array[String]
  deadline : Int32
  trial_id : String?
  notice : WirelessNotice
}

///|
pub fn WirelessStatus::encode(self : WirelessStatus) -> String {
  @json.ToJson::to_json(self).stringify()
}

///|
pub fn WirelessStatus::decode(text : String) -> WirelessStatus raise {
  @json.from_json(@json.parse(text))
}
