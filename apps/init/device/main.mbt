///|
/// A device image uses one binary for supervised native service roles.
fn main {
  guard @roles.Layout::read() is Some(Board) &&
    @env.get_env_var("OPENLEPUS_SERVICES") is None else {
    @env.exit(64)
  }
  @env.set_env_var("OPENLEPUS_SERVICES", "native")
  fn launch(role : @roles.Role) -> @init.Launch {
    let spec = @roles.Layout::Board.spec(role)
    {
      executable: spec.executable,
      role: None,
      no_new_privs: spec.no_new_privs,
    }
  }
  @init.run_device(pair=(launch(Network), launch(Manager)))
}
