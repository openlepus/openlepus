///|
/// Run on the build host. Publish the file list last so packaging and the
/// runtime use exactly the same names for every guest profile and locale.
async fn main {
  let root = @artifacts.path("pages/")
  @fs.mkdir(root, recursive=true, allow_existing=true)
  @fs.write_text(root + "app.js", @scripts.dashboard())
  let manifest = StringBuilder()
  let device = StringBuilder()
  let tf = StringBuilder()
  async fn compressed(name : String, source : String, direct : Bool) -> Unit {
    let path = root + name + ".gz"
    let body = @process.run("gzip", ["-9nc", source], stdout=Collect, accepted_exit_code=code => {
      code == 0
    }).stdout_binary()
    @fs.write_binary(path, body)
    let entry = "file /www/\{name}.gz ${OPENLEPUS_BUILD_DIR}/pages/\{name}.gz 0644 0 0\n"
    if !name.has_prefix("tf-") {
      manifest.write_string(entry)
    }
    if !name.has_suffix(".html") || name.has_prefix("tf-") {
      tf.write_string(entry)
    }
    if direct {
      device.write_string(entry)
    }
  }
  compressed("app.js", root + "app.js", true)
  compressed("icons.svg", "apps/dashboard/public/icons.svg", true)
  async fn emit(name : String, body : String, direct : Bool) -> Unit {
    @fs.write_text(root + name, body)
    compressed(name, root + name, direct)
    let entry = "file /www/\{name} ${OPENLEPUS_BUILD_DIR}/pages/\{name} 0644 0 0\n"
    if !name.has_prefix("tf-") {
      manifest.write_string(entry)
    }
    if name == "style.css" || name.has_prefix("tf-") {
      tf.write_string(entry)
    }
    if direct {
      device.write_string(entry)
    }
  }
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
  let (pages, css) = @pages.dashboard_assets()
  emit("style.css", css, true)
  for item in pages {
    let (profile, lang, html) = item
    let name = profile.filename(lang)
    if profile is Host {
      @fs.write_text(root + name, html)
      compressed(name, root + name, false)
    } else {
      emit(name, html, profile is Router)
    }
  }
  let base = @fs.read_text("platform/linux/initramfs.list")
  @fs.write_text(root + "device.list", base + "\n" + device.to_string())
  @fs.write_text(root + "tf.list", base + "\n" + tf.to_string())
  let assets = "\n" + manifest.to_string()
  @fs.write_text(root + "board.list", base + assets)
  let shared = base +
    "file /router ${OPENLEPUS_BUILD_DIR}/aarch64/guest 0755 0 0\n" +
    assets
  @fs.write_text(root + "shared.list", shared)
  @fs.write_text(
    root + "initramfs.list",
    shared + "file /init ${OPENLEPUS_BUILD_DIR}/aarch64/init 0755 0 0\n",
  )
}
