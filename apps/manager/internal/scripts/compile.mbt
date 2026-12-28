///|
pub async fn runtime() -> String {
  @build.runtime()
}

///|
pub async fn adapter(
  wasm : Bytes,
  children~ : Array[Bytes] = [],
  shared~ : String = "/transfer.js",
) -> String {
  @build.adapter(wasm, children~, shared~)
}

///|
pub fn optimize(bytes : Bytes) -> Bytes raise {
  @build.optimize_wasm(bytes)
}

///|
pub async fn dashboard() -> String {
  if @env.args().contains("--js") {
    let host = @artifacts.path("dashboard-host.js")
    let scratch = if host.has_prefix("/") {
      host
    } else {
      guard @env.current_dir() is Some(root) else {
        fail("Cannot locate the UI build directory")
      }
      root + "/" + host
    }
    return @build.javascript(
      @artifacts.path("js/release/build/openlepus/dashboard/dashboard.js"),
      scratch~,
    )
  }
  let path = if @env.args().contains("--deployed") {
    @artifacts.path("pages/web.wasm")
  } else {
    @artifacts.dashboard_wasm()
  }
  adapter(@fs.read_binary(path))
}
