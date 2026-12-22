///|
pub fn is_router() -> Bool {
  @env.get_env_var("OPENLEPUS_ROLE") == Some("router")
}

///|
pub fn slot() -> @model.BootSlot? {
  guard is_router() else { return None }
  @env.get_env_var("OPENLEPUS_SLOT").bind(@model.BootSlot::parse)
}

///|
pub async fn trial_boot() -> Bool {
  @env.get_env_var("OPENLEPUS_TRY") == Some("1") &&
  !@fs.exists(live.path(Confirmed))
}

///|
/// PID 1 grants the direct TF profile a boot session without an installed slot.
pub fn direct_tf() -> Bool {
  is_router() &&
  @env.get_env_var("OPENLEPUS_SLOT") is None &&
  @env.get_env_var("OPENLEPUS_TF_OPERATIONS") == Some("1")
}

///|
fn boot_session() -> String? {
  guard (slot() is Some(_) || direct_tf()) &&
    @env.get_env_var("OPENLEPUS_BOOT_SESSION") is Some(session) &&
    session.length() == 36 else {
    return None
  }
  Some(session)
}

///|
pub async fn restart_allowed(request : @model.RestartRequest) -> Bool {
  live.restart_allowed(request, boot_session())
}

///|
async fn State::restart_allowed(
  self : State,
  request : @model.RestartRequest,
  session : String?,
) -> Bool {
  guard session == Some(request.restart) else { return false }
  let radio = self.radio() catch {
    err if @async.is_being_cancelled() => raise err
    _ => return false
  }
  match radio.status {
    Some(wifi) => wifi.deadline == 0
    None => radio.observation.state == Absent
  }
}
