///|
/// Run only on the build host. Keep the import URLs shared with firmware.
pub async fn compile(name : String) -> String {
  let ui = ".mooncakes/openlepus/ui/browser/"
  let app = "apps/dashboard/public/"
  let source = match name {
    "bridge.js" =>
      @fs.read_text(ui + "dom.js") +
      "\n" +
      @fs.read_text(ui + "bindings.js") +
      "\n" +
      @fs.read_text(app + "startup.js")
    "transfer.js" =>
      @fs.read_text(ui + "host.js") + "\n" + @fs.read_text(app + "transfer.js")
    "diagnostics.js" => @fs.read_text(app + name)
    _ => fail("Unknown browser entry " + name)
  }
  @evol.minify(source)
}
