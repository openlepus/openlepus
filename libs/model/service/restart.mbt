///|
/// A logical target, never a process identifier. Each variant is handled by
/// its actual supervisor; a shared provider must not be split implicitly.
#derive(Eq, Debug)
pub(all) enum RestartTarget {
  Manager
  Network
  Https
  Ntp
  LanDhcp
  LanDns
  RadioDhcp
  RadioDns
}

///|
/// Correlation and freshness only: neither identifier grants authority.
#derive(Eq, Debug)
pub(all) struct RestartRequest {
  owner : String
  operation : String
  target : RestartTarget
  epoch : UInt64
}

///|
fn RestartTarget::wire(self : RestartTarget) -> String {
  match self {
    Manager => "manager"
    Network => "network"
    Https => "httpd"
    Ntp => "ntpd"
    LanDhcp => "lan-dhcpd"
    LanDns => "lan-dnsd"
    RadioDhcp => "radio-dhcpd"
    RadioDns => "radio-dnsd"
  }
}

///|
fn restart_target(value : String) -> RestartTarget? {
  match value {
    "manager" => Some(Manager)
    "network" => Some(Network)
    "httpd" => Some(Https)
    "ntpd" => Some(Ntp)
    "lan-dhcpd" => Some(LanDhcp)
    "lan-dnsd" => Some(LanDns)
    "radio-dhcpd" => Some(RadioDhcp)
    "radio-dnsd" => Some(RadioDns)
    _ => None
  }
}

///|
/// Current network-owner identities. None means the role cannot currently be
/// replaced or safely retried.
#derive(Eq, Debug)
pub(all) struct RestartSnapshot {
  owner : String
  lan_dhcp : UInt64?
  lan_dns : UInt64?
  https : UInt64?
  ntp : UInt64?
}

///|
/// PID 1 owns these two roles. A missing epoch means that the instance is
/// not eligible for a new request, including while it is being replaced.
#derive(Eq, Debug)
pub(all) struct SupervisorRestartSnapshot {
  owner : String
  manager : UInt64?
  network : UInt64?
}

///|
pub fn SupervisorRestartSnapshot::encode(
  self : SupervisorRestartSnapshot,
) -> String raise {
  guard restart_id_valid(self.owner) &&
    self.manager != Some(0UL) &&
    self.network != Some(0UL) else {
    fail("invalid supervisor snapshot")
  }
  fn epoch(value : UInt64?) -> Json {
    match value {
      None => Json::null()
      Some(value) => Json::string(value.to_string())
    }
  }
  let value : Json = {
    "owner": Json::string(self.owner),
    "manager": epoch(self.manager),
    "network": epoch(self.network),
  }
  value.stringify()
}

///|
pub fn SupervisorRestartSnapshot::decode(
  text : String,
) -> SupervisorRestartSnapshot raise {
  guard text.length() <= 512 else { fail("supervisor snapshot too large") }
  let value = @json.parse(text, reject_duplicate_keys=true)
  guard value is Object(fields) &&
    fields.length() == 3 &&
    value
    is { "owner": String(owner), "manager": manager, "network": network, .. } &&
    restart_id_valid(owner) else {
    fail("invalid supervisor snapshot")
  }
  { owner, manager: snapshot_epoch(manager), network: snapshot_epoch(network), }
}

///|
/// An operator chooses one role from an observed owner snapshot. These
/// freshness fields are not credentials and do not authorize the action.
#derive(Eq, Debug)
pub(all) struct RestartIntent {
  operation : String?
  owner : String
  target : RestartTarget
  epoch : UInt64
}

///|
/// A reviewed PID 1 role. It is a freshness token, not authorization, and
/// deliberately carries no PID or process-control operation.
#derive(Eq, Debug)
pub(all) struct SupervisorRestartIntent {
  owner : String
  operation : String
  target : RestartTarget
  epoch : UInt64
}

///|
pub fn SupervisorRestartIntent::encode(
  self : SupervisorRestartIntent,
) -> String raise {
  guard restart_id_valid(self.owner) &&
    restart_id_valid(self.operation) &&
    self.epoch > 0UL &&
    self.target is (Manager | Network) else {
    fail("invalid supervisor restart intent")
  }
  let value : Json = {
    "owner": Json::string(self.owner),
    "operation": Json::string(self.operation),
    "target": Json::string(self.target.wire()),
    "epoch": Json::string(self.epoch.to_string()),
  }
  value.stringify()
}

///|
pub fn SupervisorRestartIntent::decode(
  text : String,
) -> SupervisorRestartIntent raise {
  guard text.length() <= 512 else { fail("supervisor intent too large") }
  let value = @json.parse(text, reject_duplicate_keys=true)
  guard value is Object(fields) &&
    fields.length() == 4 &&
    value
    is {
      "owner": String(owner),
      "operation": String(operation),
      "target": String(target),
      "epoch": epoch,
      ..
    } &&
    restart_id_valid(owner) &&
    restart_id_valid(operation) &&
    restart_target(target) is Some(selected) &&
    selected is (Manager | Network) &&
    snapshot_epoch(epoch) is Some(epoch) else {
    fail("invalid supervisor restart intent")
  }
  { owner, operation, target: selected, epoch, }
}

///|
/// The operation ID is issued by the caller before the manager is restarted.
/// Reusing it after reconnect lets PID 1 return the original bounded result.
pub fn SupervisorRestartIntent::request(
  self : SupervisorRestartIntent,
) -> RestartRequest {
  {
    owner: self.owner,
    operation: self.operation,
    target: self.target,
    epoch: self.epoch,
  }
}

///|
pub fn RestartIntent::encode(self : RestartIntent) -> String raise {
  if self.target is Https && self.operation is Some(operation) {
    let request : RestartRequest = {
      owner: self.owner,
      operation,
      target: self.target,
      epoch: self.epoch,
    }
    return request.encode()
  }
  guard self.operation is None &&
    restart_id_valid(self.owner) &&
    self.epoch > 0UL &&
    self.target is (LanDhcp | LanDns | Ntp) else {
    fail("invalid restart intent")
  }
  let value : Json = {
    "owner": Json::string(self.owner),
    "target": Json::string(self.target.wire()),
    "epoch": Json::string(self.epoch.to_string()),
  }
  value.stringify()
}

///|
pub fn RestartIntent::decode(text : String) -> RestartIntent raise {
  guard text.length() <= 512 else { fail("restart intent too large") }
  let value = @json.parse(text, reject_duplicate_keys=true)
  if value is { "operation": _, .. } {
    let request = RestartRequest::decode(text)
    guard request.target is Https else { fail("unexpected restart operation") }
    return {
      owner: request.owner,
      operation: Some(request.operation),
      target: Https,
      epoch: request.epoch,
    }
  }
  guard value is Object(fields) &&
    fields.length() == 3 &&
    value
    is { "owner": String(owner), "target": String(target), "epoch": epoch, .. } &&
    restart_id_valid(owner) &&
    restart_target(target) is Some(selected) &&
    selected is (LanDhcp | LanDns | Ntp) &&
    snapshot_epoch(epoch) is Some(epoch) else {
    fail("invalid restart intent")
  }
  { owner, target: selected, epoch, operation: None, }
}

///|
fn snapshot_epoch(value : Json) -> UInt64? raise {
  match value {
    Null => None
    String(number) => {
      guard !number.is_empty() && number.iter().all(c => c.is_ascii_digit()) else {
        fail("invalid restart epoch")
      }
      let epoch = @string.parse_uint64(number)
      guard epoch > 0UL && epoch.to_string() == number else {
        fail("invalid restart epoch")
      }
      Some(epoch)
    }
    _ => fail("invalid restart epoch")
  }
}

///|
pub fn RestartSnapshot::encode(self : RestartSnapshot) -> String raise {
  guard restart_id_valid(self.owner) &&
    self.lan_dhcp != Some(0UL) &&
    self.lan_dns != Some(0UL) &&
    self.https != Some(0UL) &&
    self.ntp != Some(0UL) else {
    fail("invalid restart snapshot")
  }
  fn epoch(value : UInt64?) -> Json {
    match value {
      None => Json::null()
      Some(value) => Json::string(value.to_string())
    }
  }
  let value : Json = {
    "owner": Json::string(self.owner),
    "lan-dhcpd": epoch(self.lan_dhcp),
    "lan-dnsd": epoch(self.lan_dns),
    "httpd": epoch(self.https),
    "ntpd": epoch(self.ntp),
  }
  value.stringify()
}

///|
pub fn RestartSnapshot::decode(text : String) -> RestartSnapshot raise {
  guard text.length() <= 512 else { fail("restart snapshot too large") }
  let value = @json.parse(text, reject_duplicate_keys=true)
  guard value is Object(fields) &&
    fields.length() == 5 &&
    value
    is {
      "owner": String(owner),
      "lan-dhcpd": dhcp,
      "lan-dnsd": dns,
      "httpd": https,
      "ntpd": ntp,
      ..
    } &&
    restart_id_valid(owner) else {
    fail("invalid restart snapshot")
  }
  {
    owner,
    lan_dhcp: snapshot_epoch(dhcp),
    lan_dns: snapshot_epoch(dns),
    https: snapshot_epoch(https),
    ntp: snapshot_epoch(ntp),
  }
}

///|
/// This encoding carries no credentials. Authentication is a separate local
/// transport and, for Web callers, an authenticated operator session.
pub fn RestartRequest::encode(self : RestartRequest) -> String raise {
  guard restart_id_valid(self.owner) &&
    restart_id_valid(self.operation) &&
    self.epoch > 0UL else {
    fail("invalid restart request")
  }
  let value : Json = {
    "owner": Json::string(self.owner),
    "operation": Json::string(self.operation),
    "target": Json::string(self.target.wire()),
    "epoch": Json::string(self.epoch.to_string()),
  }
  let result = value.stringify()
  guard result.length() <= 512 else { fail("restart request too large") }
  result
}

///|
/// Reject duplicate and unknown fields, malformed identities, noncanonical
/// integers and unknown targets before the request reaches an owner.
pub fn RestartRequest::decode(text : String) -> RestartRequest raise {
  guard text.length() <= 512 else { fail("restart request too large") }
  let value = @json.parse(text, reject_duplicate_keys=true)
  guard value is Object(fields) &&
    fields.length() == 4 &&
    value
    is {
      "owner": String(owner),
      "operation": String(operation),
      "target": String(target),
      "epoch": String(number),
      ..
    } &&
    restart_id_valid(owner) &&
    restart_id_valid(operation) &&
    !number.is_empty() &&
    number.iter().all(c => c.is_ascii_digit()) &&
    restart_target(target) is Some(selected) else {
    fail("invalid restart request")
  }
  let epoch = @string.parse_uint64(number)
  guard epoch > 0UL && epoch.to_string() == number else {
    fail("invalid restart epoch")
  }
  { owner, operation, target: selected, epoch, }
}

///|
#derive(Eq, Debug)
pub(all) enum RestartResult {
  RestartSucceeded
  RestartFailed
}

///|
#derive(Eq, Debug)
pub(all) enum RestartAdmission {
  Accepted
  Pending
  Finished(RestartResult)
  Invalid
  Stale
  Unavailable
  Busy
  Conflict
}

///|
/// A response never contains a PID or authorizes a later request.
pub fn RestartAdmission::wire(self : RestartAdmission) -> String {
  match self {
    Accepted => "accepted"
    Pending => "pending"
    Finished(RestartSucceeded) => "succeeded"
    Finished(RestartFailed) => "failed"
    Invalid => "invalid"
    Stale => "stale"
    Unavailable => "unavailable"
    Busy => "busy"
    Conflict => "conflict"
  }
}

///|
pub fn RestartAdmission::from_wire(value : String) -> RestartAdmission? {
  match value {
    "accepted" => Some(Accepted)
    "pending" => Some(Pending)
    "succeeded" => Some(Finished(RestartSucceeded))
    "failed" => Some(Finished(RestartFailed))
    "invalid" => Some(Invalid)
    "stale" => Some(Stale)
    "unavailable" => Some(Unavailable)
    "busy" => Some(Busy)
    "conflict" => Some(Conflict)
    _ => None
  }
}

///|
priv enum RestartState {
  Empty
  Running(RestartRequest)
  Done(RestartRequest, RestartResult)
}

///|
/// One bounded slot per owner. Its owner must serialize calls and perform
/// authentication and target admission independently. The slot is in memory,
/// not durable across owner replacement; use the supervisor for results that
/// must survive the restarted process.
struct RestartGate {
  owner : String
  mut state : RestartState
}

///|
fn restart_id_valid(id : String) -> Bool {
  !id.is_empty() &&
  id.length() <= 64 &&
  id
  .iter()
  .all(c => {
    c.is_ascii_alphabetic() || c.is_ascii_digit() || c == '-' || c == '_'
  })
}

///|
/// The generation is an opaque correlation value issued by the owner. It is
/// deliberately not a secret and cannot authenticate a sender.
pub fn RestartGate::new(owner : String) -> RestartGate? {
  if restart_id_valid(owner) {
    Some({ owner, state: restart_initial(), })
  } else {
    None
  }
}

///|
/// Call only after authenticating the peer and selecting this actual owner.
/// `epoch` and `available` must be read from the selected target under the
/// owner's serialization, including trial and shutdown restrictions.
pub fn RestartGate::admit(
  self : RestartGate,
  request : RestartRequest,
  epoch~ : UInt64,
  available~ : Bool,
) -> RestartAdmission {
  let (same_id, exact) = match self.state {
    Empty => (false, false)
    Running(prior) | Done(prior, _) =>
      (request.operation == prior.operation, request == prior)
  }
  let (state, decision) = self.state.admission(
    request,
    valid=restart_id_valid(request.operation),
    owner_matches=request.owner == self.owner,
    same_id~,
    exact~,
    epoch~,
    available~,
  )
  self.state = state
  decision
}

///|
/// The adapter supplies validated syntax and an atomic target snapshot.
/// Only Accepted starts work. Retries consult the slot before the live epoch.
fn RestartState::admission(
  self : RestartState,
  request : RestartRequest,
  valid~ : Bool,
  owner_matches~ : Bool,
  same_id~ : Bool,
  exact~ : Bool,
  epoch~ : UInt64,
  available~ : Bool,
) -> (RestartState, RestartAdmission) where {
  proof_ensure: out => {
    restart_step(
      self, request, valid, owner_matches, same_id, epoch, available, out,
    )
  },
  proof_ensure: out => {
    !valid ||
    request.epoch == 0UL ||
    !owner_matches ||
    retry_reply(self, same_id, exact, out)
  },
} {
  if !valid || request.epoch == 0UL {
    (self, Invalid)
  } else if !owner_matches {
    (self, Stale)
  } else {
    match self {
      Running(_) =>
        if !same_id {
          (self, Busy)
        } else if exact {
          (self, Pending)
        } else {
          (self, Conflict)
        }
      Done(_, result) if same_id =>
        if exact {
          (self, Finished(result))
        } else {
          (self, Conflict)
        }
      Empty | Done(_, _) =>
        if !(request.epoch == epoch) {
          (self, Stale)
        } else if !available {
          (self, Unavailable)
        } else {
          (Running(request), Accepted)
        }
    }
  }
}

///|
fn restart_initial() -> RestartState where {
  proof_ensure: state => same_payload(state, Empty),
} {
  Empty
}

///|
/// Cancellation completes the matching request with RestartFailed.
fn RestartState::completion(
  self : RestartState,
  exact : Bool,
  outcome : RestartResult,
) -> RestartState? where {
  proof_ensure: out => restart_completed(self, exact, outcome, out),
} {
  match self {
    Running(active) if exact => Some(Done(active, outcome))
    _ => None
  }
}

///|
/// Only the admitted operation can publish its terminal outcome. A late
/// completion cannot overwrite a newer operation or a finished result.
pub fn RestartGate::finish(
  self : RestartGate,
  request : RestartRequest,
  result : RestartResult,
) -> Bool {
  let exact = self.state is Running(active) && active == request
  guard self.state.completion(exact, result) is Some(next) else { return false }
  self.state = next
  true
}
