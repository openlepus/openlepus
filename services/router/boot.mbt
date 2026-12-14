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
