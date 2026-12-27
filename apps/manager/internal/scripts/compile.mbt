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
  let path = if @env.args().contains("--deployed") {
    @artifacts.path("pages/web.wasm")
  } else {
    @artifacts.dashboard_wasm()
  }
  adapter(@fs.read_binary(path))
}
