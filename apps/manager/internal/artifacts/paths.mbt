///|
/// Locate a file produced on the build host. Guest paths are fixed by the image.
pub fn path(relative : String) -> String {
  let root = @env.get_env_var("OPENLEPUS_BUILD_DIR")
    .filter(p => !p.is_empty())
    .unwrap_or("_build")
  "\{root}/\{relative}"
}

///|
/// Resolve the host dashboard at compile time. Never fall back to another
/// profile, which could contain assets from a different source revision.
pub fn dashboard_wasm() -> String {
  path("wasm-gc/\{PROFILE}/build/openlepus/dashboard/dashboard.wasm")
}
