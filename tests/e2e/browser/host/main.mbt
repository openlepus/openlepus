///|
/// Keep the existing independent archive and identity checks until their
/// fixture migrates. Pass only numeric metrics back to the native size tool.
async fn sizes(profile : String) -> Unit {
  let url = @url.pathToFileURL("tests/e2e/device-archive.mjs").to_string()
  let pending : @js.Promise[@js.Any] = @global.dynamic_import(url).cast()
  let archive = pending.wait()
  let result : @js.Promise[@js.Any] = archive
    ._call("productionSizes", [@js.any(profile)])
    .cast()
  let metrics = result.wait()
  for key in @js.object_keys(metrics) {
    let n : Int32 = metrics[key].cast()
    println("\{key} \{n}")
  }
}

///|
async fn main {
  match @env.args()[2:] {
    ["runtime-info"] => {
      println(@process.version())
      println(
        "Node OpenSSL " +
        @js.global_this()["process"]["versions"]["openssl"].to_string(),
      )
    }
    ["archive-sizes", root, profile] => {
      @process.chdir(root)
      sizes(profile) catch {
        _ =>
          fail("Production archive, dependencies or identity profile mismatch")
      }
    }
    _ => fail("expected runtime-info or archive-sizes")
  }
}
