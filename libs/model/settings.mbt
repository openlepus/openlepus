///|
/// Time to confirm a wired or wireless change after activation, in seconds.
pub const NETWORK_TRIAL_SECONDS : Int32 = 30

///|
/// The caller chooses how to present validation failures.
#derive(Eq, Debug)
pub(all) enum SettingsProblem {
  WanRange
  WanGateway
  LanRange
  PoolSubnet
  PoolOrder
  PoolConflict
  SsidInvalid
  PasswordInvalid
}

///|
/// Static IPv4 lab settings. The controlled uplink is always a /24.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct Settings {
  wan : String
  gateway : String
  lan : String
  first : String
  last : String
  allow_http : Bool
}

///|
pub fn Settings::initial() -> Settings {
  {
    wan: "192.0.2.2",
    gateway: "192.0.2.1",
    lan: "10.42.0.1",
    first: "10.42.0.100",
    last: "10.42.0.150",
    allow_http: true,
  }
}

///|
fn ipv4(text : String) -> Array[Int32]? {
  let parts = text.split(".").to_array()
  guard parts.length() == 4 else { return None }
  let bytes = []
  for word in parts {
    guard word.length() <= 3 && word.iter().all(c => c.is_ascii_digit()) else {
      return None
    }
    let n = @string.parse_int(word, radix=10) catch { _ => return None }
    guard n <= 255 && n.to_string() == word.to_owned() else { return None }
    bytes.push(n)
  }
  guard bytes[3] > 0 && bytes[3] < 255 else { return None }
  Some(bytes)
}

///|
/// Validate canonical host addresses before generating any kernel or daemon input.
pub fn Settings::problem(self : Settings) -> SettingsProblem? {
  guard ipv4(self.wan) is Some([192, 0, 2, _]) &&
    ipv4(self.gateway) is Some([192, 0, 2, _]) else {
    return Some(WanRange)
  }
  guard self.wan != self.gateway else { return Some(WanGateway) }
  guard ipv4(self.lan) is Some([10, 42, net, host]) else {
    return Some(LanRange)
  }
  guard ipv4(self.first) is Some([10, 42, a, start]) &&
    ipv4(self.last) is Some([10, 42, b, end]) &&
    a == net &&
    b == net else {
    return Some(PoolSubnet)
  }
  guard start <= end else { return Some(PoolOrder) }
  guard host < start || host > end else { return Some(PoolConflict) }
  None
}

///|
pub fn Settings::encode(self : Settings) -> String {
  @json.ToJson::to_json(self).stringify()
}

///|
pub fn Settings::decode(text : String) -> Settings raise {
  let data = @json.parse(text, reject_duplicate_keys=true)
  guard data is Object(fields) && fields.length() == 6 else {
    fail("invalid settings fields")
  }
  @json.from_json(data)
}
