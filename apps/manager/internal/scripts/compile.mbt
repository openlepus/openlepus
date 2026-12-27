///|
fn root() -> String {
  @env.get_env_var("OPENLEPUS_UI_ROOT").unwrap_or(".mooncakes/openlepus/ui")
}

///|
pub async fn runtime() -> String {
  @build.runtime(root=root())
}

///|
pub async fn adapter(
  wasm : Bytes,
  children~ : Array[Bytes] = [],
  shared~ : String = "/transfer.js",
) -> String {
  @build.adapter(wasm, children~, root=root(), shared~)
}

///|
pub fn optimize(bytes : Bytes) -> Bytes raise {
  @build.optimize_wasm(bytes)
}

///|
pub async fn dashboard() -> String {
  let path = if @env.args().contains("--deployed") {
    @artifacts.path("pages/web.wasm")
  } else {
    @artifacts.dashboard_wasm()
  }
  adapter(@fs.read_binary(path))
}
