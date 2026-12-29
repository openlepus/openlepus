///|
/// Generate only the ESP pages. Linux manifests and bundles are independent.
async fn main {
  let root = @artifacts.path("pages/")
  @fs.mkdir(root, recursive=true, allow_existing=true)
  for
    entry in [
      ("STA", @pages.Station),
      ("SETUP", @pages.Setup),
      ("ROUTER", @pages.Lab),
      ("APSTA", @pages.Dual),
    ] {
    let (variant, mode) = entry
    let (plug, sheet) = @pages.plug_assets(mode~)
    @fs.write_text(root + "plug-" + variant + ".html", plug)
    @fs.write_text(root + "plug-" + variant + ".css", sheet)
  }
}
