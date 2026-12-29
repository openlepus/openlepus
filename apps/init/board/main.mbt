///|
/// The hardware TF and Live images share this entry. Keep the controller as the
/// parent of every LAN worker and reject service overrides from bootargs.
fn main {
  @env.set_env_var("OPENLEPUS_DEFAULT_WAN", "dhcp")
  @init.run_device()
}
