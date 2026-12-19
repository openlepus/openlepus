///|
/// Only the hardware TF image uses this entry. Keep the controller as the
/// parent of every LAN worker and reject service overrides from bootargs.
fn main {
  guard @profile.Layout::read() is Some(Single) &&
    @env.get_env_var("OPENLEPUS_SERVICES") is None else {
    @env.exit(64)
  }
  @env.set_env_var("OPENLEPUS_SERVICES", "native")
  @env.set_env_var("OPENLEPUS_DEFAULT_WAN", "dhcp")
  fn launch(role : @profile.Role) -> @init.Launch {
    let spec = @profile.Layout::Single.spec(role)
    {
      executable: spec.executable,
      role: Some(role.argument()),
      no_new_privs: spec.no_new_privs,
    }
  }
  @init.run_device(pair=(launch(Network), launch(Manager)))
}
