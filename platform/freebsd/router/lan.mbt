///|
extern "C" fn nonce() -> UInt64 = "bsd_nonce"

///|
extern "C" fn lan_set(n : Int32) -> Int32 = "lan_set"

///|
extern "C" fn lan_read() -> Int32 = "lan_read"

///|
extern "C" fn commit(n : Int32) -> Int32 = "lan_commit"

///|
extern "C" fn saved() -> Int32 = "lan_saved"

///|
priv struct State {
  mut last : Int32
  mut candidate : Int32
  mut deadline : Int32
  mut id : String?
}

///|
let state : State = { last: 1, candidate: 0, deadline: 0, id: None, }

///|
fn ip(n : Int32) -> String {
  "10.42.0." + n.to_string()
}

///|
fn now() -> Int32 {
  value(0).to_int()
}

///|
fn expire(hub : @feed.Hub) -> Unit {
  if state.deadline > 0 && now() >= state.deadline && lan_set(state.last) == 0 {
    state.deadline = 0
    state.id = None
    hub.network_changed()
  }
}

///|
fn reading() -> @metrics.NetworkReading? {
  let n = lan_read()
  guard n > 0 else { return None }
  let s = @model.Settings::initial()
  let settings = { ..s, lan: ip(n), }
  Some({
    sample: None,
    state: {
      controller: Some(Current),
      storage: None,
      wired_request: None,
      wireless_request: None,
      health: None,
      wireless_subnet: None,
      wireless: None,
      boot_session: None,
      release: None,
      slot: None,
      trial: false,
      wan: { address: "", rx: "0", tx: "0", },
      uplink: None,
      lan: { address: ip(n) + "/24", rx: "0", tx: "0", },
      traffic: None,
      online: false,
      evidence: None,
      leases: [],
      dhcp: None,
      dns: None,
      settings,
      setup_lan: None,
      deadline: state.deadline,
      trial_id: state.id,
    },
  })
}

///|
async fn submit(
  call : @protocol.Call,
  lang : @ui.Locale,
  body : Body,
  hub : @feed.Hub,
) -> ResultBody {
  guard call.origin == "https://" + call.host &&
    call.mime == "application/json" &&
    call.address == "127.0.0.1" &&
    @routes.dashboard(Post, call.target) is Submit &&
    @model.AdminAction::parse(call.target) is Some(Configure(Wired, op)) else {
    return message(lang, 403, LocalOnly)
  }
  guard read_body(body, limit=4096) is Some(data) else {
    return message(lang, 413, SettingsLarge)
  }
  let raw = @utf8.decode(data)
  expire(hub)
  match op {
    Apply => {
      guard state.deadline == 0 else { return message(lang, 409, TrialPending) }
      let s = @model.Settings::decode(raw) catch {
        _ => return message(lang, 400, SettingsFormat)
      }
      let base = @model.Settings::initial()
      guard s.problem() is None && { ..s, lan: base.lan, } == base else {
        return message(lang, 422, SettingsFormat)
      }
      let n = if s.lan == ip(2) {
        2
      } else if s.lan == ip(3) {
        3
      } else if s.lan == ip(1) {
        1
      } else {
        0
      }
      guard n > 0 && n != state.last else {
        return message(lang, 422, SettingsFormat)
      }
      guard lan_read() == state.last && lan_set(n) == 0 else {
        return message(lang, 500, SettingsFailed)
      }
      state.deadline = now() + 30
      state.candidate = n
      state.id = Some(nonce().to_string())
      hub.network_changed()
      message(lang, 202, WiredApplying)
    }
    Confirm => {
      let ack = @model.Confirmation::decode(raw) catch {
        _ => return message(lang, 409, TrialExpired)
      }
      guard now() < state.deadline && ack.matches(state.id, state.deadline) else {
        return message(lang, 409, TrialExpired)
      }
      let n = lan_read()
      guard n == state.candidate && commit(n) == 0 else {
        return message(lang, 500, SettingsFailed)
      }
      state.last = n
      state.deadline = 0
      state.id = None
      hub.network_changed()
      message(lang, 202, UpdateConfirmed)
    }
  }
}
