///|
/// An acknowledgement is bound to the particular activation, even when a
/// later trial uses the same address and boot-relative deadline.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct Confirmation {
  trial_id : String
  deadline : Int32
}

///|
pub fn Confirmation::encode(self : Confirmation) -> String {
  @json.ToJson::to_json(self).stringify()
}

///|
pub fn Confirmation::decode(text : String) -> Confirmation raise {
  let data = @json.parse(text, reject_duplicate_keys=true)
  guard data is Object(fields) && fields.length() == 2 else {
    fail("invalid confirmation")
  }
  @json.from_json(data)
}

///|
/// A public trial can be visible without enough information to confirm it.
/// Identity and deadline bind the request. The owner still rechecks time.
pub fn Confirmation::from_trial(
  trial_id : String?,
  deadline : Int32,
) -> Confirmation? {
  guard deadline > 0 && trial_id is Some(id) && !id.is_empty() else {
    return None
  }
  Some({ trial_id: id, deadline, })
}

///|
pub fn Confirmation::matches(
  self : Confirmation,
  trial_id : String?,
  deadline : Int32,
) -> Bool {
  Confirmation::from_trial(trial_id, deadline) == Some(self)
}

///|
/// Only canonical IPv4 addresses can become clickable LAN setup links.
///
/// ```mbt check
/// test {
///   let lan = @model.Settings::initial().lan
///   assert_eq(@model.management_url(lan), Some("https://10.42.0.1/"))
/// }
/// ```
pub fn management_url(address : String) -> String? {
  guard ipv4(address) is Some(_) else { return None }
  Some("https://\{address}/")
}

///|
pub const RESET_CONFIRMATION : String = "RESET"

///|
pub fn reset_body() -> String {
  Json::string(RESET_CONFIRMATION).stringify()
}

///|
/// A direct TF reset must carry both the typed confirmation and the
/// session that was active when the operator opened the review.
pub fn tf_reset_body(session : String) -> String {
  let body : Json = { "reset": RESET_CONFIRMATION, "boot": session }
  body.stringify()
}

///|
pub fn decode_tf_reset(text : String) -> RestartRequest raise {
  let data = @json.parse(text, reject_duplicate_keys=true)
  guard data is Object(fields) &&
    fields.length() == 2 &&
    fields.get("reset") == Some(Json::string(RESET_CONFIRMATION)) &&
    fields.get("boot") is Some(String(session)) &&
    session.length() == 36 else {
    fail("invalid TF reset request")
  }
  { restart: session, }
}

///|
/// Bind a restart request to the boot the operator reviewed.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct RestartRequest {
  restart : String
}

///|
pub fn RestartRequest::encode(self : RestartRequest) -> String {
  @json.to_json(self).stringify()
}

///|
pub fn RestartRequest::decode(text : String) -> RestartRequest raise {
  let data = @json.parse(text, reject_duplicate_keys=true)
  guard data is Object(fields) && fields.length() == 1 else {
    fail("invalid restart request")
  }
  let request : RestartRequest = @json.from_json(data)
  guard request.restart.length() == 36 else { fail("invalid boot session") }
  request
}

///|
#derive(Eq, Debug)
pub(all) enum NetworkKind {
  Wired
  Wireless
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum TrialAction {
  Apply
  Confirm
}

///|
#derive(Eq, Debug)
pub(all) enum SystemAction {
  Install
  Confirm
  Restart
  Reset
}

///|
/// POST endpoints shared by the browser and manager. Only the HTTP boundary
/// handles their wire spelling.
#derive(Eq, Debug)
pub(all) enum AdminAction {
  Configure(NetworkKind, TrialAction)
  System(SystemAction)
  ServiceRestart
  ServiceResult
  ManagerRestart
  NetworkRestart
  ManagerResult
  NetworkResult
}

///|
pub fn AdminAction::path(self : AdminAction) -> String {
  match self {
    Configure(Wired, Apply) => "/api/v1/config"
    Configure(Wired, Confirm) => "/api/v1/confirm"
    Configure(Wireless, Apply) => "/api/v1/wireless"
    Configure(Wireless, Confirm) => "/api/v1/wireless/confirm"
    System(Install) => "/api/v1/update"
    System(Confirm) => "/api/v1/update/confirm"
    System(Restart) => "/api/v1/restart"
    System(Reset) => "/api/v1/reset"
    ManagerRestart => "/api/v1/service/manager"
    NetworkRestart => "/api/v1/service/network"
    ManagerResult => "/api/v1/service/manager/result"
    NetworkResult => "/api/v1/service/network/result"
    ServiceResult => "/api/v1/service/restart/result"
    ServiceRestart => "/api/v1/service/restart"
  }
}

///|
let actions : Array[AdminAction] = [
  Configure(Wired, Apply),
  Configure(Wired, Confirm),
  Configure(Wireless, Apply),
  Configure(Wireless, Confirm),
  System(Install),
  System(Confirm),
  System(Restart),
  System(Reset),
  ServiceRestart,
  ServiceResult,
  ManagerRestart,
  NetworkRestart,
  ManagerResult,
  NetworkResult,
]

///|
pub fn AdminAction::parse(path : String) -> AdminAction? {
  for action in actions {
    if action.path() == path {
      return Some(action)
    }
  }
  None
}
