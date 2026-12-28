///|
/// Run on the build host. Publish the file list last so packaging and the
/// runtime use exactly the same names for every guest profile and locale.
async fn main {
  let wasm = !@env.args().contains("--js")
  let root = @artifacts.path("pages/")
  @fs.mkdir(root, recursive=true, allow_existing=true)
  for script in ["bridge.js", "transfer.js"] {
    @fs.write_text(
      root + script,
      if script == "bridge.js" {
        @scripts.dashboard(wasm~)
      } else {
        @scripts.runtime()
      },
    )
  }
  let manifest = StringBuilder()
  let device = StringBuilder()
  let tf = StringBuilder()
  async fn emit(name : String, body : String, direct : Bool) -> Unit {
    @fs.write_text(root + name, body)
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
  let (pages, css) = @pages.dashboard_assets(wasm~)
  emit("style.css", css, true)
  for item in pages {
    let (profile, lang, html) = item
    let name = profile.filename(lang)
    if profile is Host {
      @fs.write_text(root + name, html)
    } else {
      emit(name, html, profile is Router)
    }
  }
  let base = @fs.read_text("platform/linux/initramfs.list") +
    (if wasm {
      "file /www/web.wasm ${OPENLEPUS_BUILD_DIR}/pages/web.wasm 0644 0 0\n"
    } else {
      ""
    })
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
