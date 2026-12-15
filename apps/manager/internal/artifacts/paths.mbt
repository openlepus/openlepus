///|
/// Locate a file produced on the build host. Guest paths are fixed by the image.
pub fn path(relative : String) -> String {
  let root = @env.get_env_var("OPENLEPUS_BUILD_DIR")
    .filter(p => !p.is_empty())
    .unwrap_or("_build")
  "\{root}/\{relative}"
}
