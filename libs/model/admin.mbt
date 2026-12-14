///|
pub const RESET_CONFIRMATION : String = "RESET"

///|
pub fn reset_body() -> String {
  Json::string(RESET_CONFIRMATION).stringify()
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
  Reset
}

///|
/// POST endpoints shared by the browser and manager. Only the HTTP boundary
/// handles their wire spelling.
#derive(Eq, Debug)
pub(all) enum AdminAction {
  Configure(NetworkKind, TrialAction)
  System(SystemAction)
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
    System(Reset) => "/api/v1/reset"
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
  System(Reset),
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
