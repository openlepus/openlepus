///|
pub async fn dashboard() -> String {
  @build.javascript(
    @artifacts.path("js/release/build/openlepus/dashboard/dashboard.js"),
  )
}

///|
/// A complete firmware response must fit the TCP send buffer.
pub async fn firmware(name : String, child~ : Bool = false) -> Bytes {
  let entry = @artifacts.path(
    "js/release/build/openlepus/dashboard/\{name}/\{name}.js",
  )
  let path = @artifacts.path("rescue-\{name}.js")
  @fs.write_text(path, @build.javascript(entry, child~))
  @process.run("gzip", ["-9nc", path], stdout=Collect, accepted_exit_code=code => {
    code == 0
  }).stdout_binary()
}
