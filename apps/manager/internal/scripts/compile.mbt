///|
fn ui_root() -> String {
  @env.get_env_var("OPENLEPUS_UI_ROOT").unwrap_or(".mooncakes/openlepus/ui")
}

///|
pub async fn runtime() -> String {
  @build.runtime(root=ui_root())
}

///|
pub async fn adapter(
  wasm : Bytes,
  children~ : Array[Bytes] = [],
  shared~ : String = "/transfer.js",
) -> String {
  @build.adapter(wasm, children~, shared~, root=ui_root())
}

///|
pub fn optimize(bytes : Bytes) -> Bytes raise {
  @build.optimize_wasm(bytes)
}

///|
pub async fn dashboard() -> String {
  if @env.args().contains("--js") {
    return @build.javascript(
      @artifacts.path("js/release/build/openlepus/dashboard/dashboard.js"),
      scratch=@artifacts.path("dashboard-host.js"),
      root=ui_root(),
    )
  }
  let path = if @env.args().contains("--deployed") {
    @artifacts.path("pages/web.wasm")
  } else {
    @artifacts.dashboard_wasm()
  }
  adapter(@fs.read_binary(path))
}
