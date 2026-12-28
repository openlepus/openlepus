///|
pub async fn dashboard() -> String {
  @build.javascript(
    @artifacts.path("js/release/build/openlepus/dashboard/dashboard.js"),
    root=ui_root(),
  )
}

///|
/// A complete firmware response must fit the TCP send buffer.
pub async fn firmware(name : String, child~ : Bool = false) -> Bytes {
  let entry = @artifacts.path(
    "js/release/build/openlepus/dashboard/\{name}/\{name}.js",
  )
  let path = @artifacts.path("rescue-\{name}.js")
  @fs.write_text(path, @build.javascript(entry, child~, root=ui_root()))
  @process.run("gzip", ["-9nc", path], stdout=Collect, accepted_exit_code=code => {
    code == 0
  }).stdout_binary()
}

///|
fn ui_root() -> String {
  @env.get_env_var("OPENLEPUS_UI_ROOT").unwrap_or(".mooncakes/openlepus/ui")
}
