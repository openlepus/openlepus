///|
/// Installed Linux uses the same service roles as a device image, with a
/// separately selected boot profile. The image supplies its board mapping.
fn main {
  @init.run_installed()
}
