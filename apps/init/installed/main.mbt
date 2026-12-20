///|
/// Installed Linux uses the same service roles as a device image, with a
/// separately selected boot profile. The image supplies its board mapping.
fn main {
  guard @roles.Layout::read() is Some(Installed) &&
    @env.get_env_var("OPENLEPUS_SERVICES") is None else {
    @env.exit(64)
  }
  @env.set_env_var("OPENLEPUS_SERVICES", "native")
  fn launch(role : @roles.Role) -> @init.Launch {
    let spec = @roles.Layout::Installed.spec(role)
    {
      executable: spec.executable,
      role: None,
      no_new_privs: spec.no_new_privs,
    }
  }
  @init.run_installed((launch(Network), launch(Manager)))
}
