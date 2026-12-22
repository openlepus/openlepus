///|
/// Run on the build host. Publish the file list last so packaging and the
/// runtime use exactly the same names for every guest profile and locale.
async fn main {
  let root = @artifacts.path("pages/")
  @fs.mkdir(root, recursive=true, allow_existing=true)
  let manifest = StringBuilder()
  let device = StringBuilder()
  async fn emit(name : String, body : String, direct : Bool) -> Unit {
    @fs.write_text(root + name, body)
    let entry = "file /www/\{name} ${OPENLEPUS_BUILD_DIR}/pages/\{name} 0644 0 0\n"
    manifest.write_string(entry)
    if direct {
      device.write_string(entry)
    }
  }
  emit("style.css", @pages.dashboard_css(), true)
  for profile in [@pages.Guest, @pages.Router, @pages.System] {
    for lang in [@ui.ZhCN, @ui.En] {
      emit(profile.filename(lang), profile.html(lang~), profile is Router)
    }
  }
  let base = @fs.read_text("platform/linux/initramfs.list")
  @fs.write_text(root + "device.list", base + "\n" + device.to_string())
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
