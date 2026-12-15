///|
/// Run on the build host. Publish the file list last so packaging and the
/// runtime use exactly the same names for every guest profile and locale.
async fn main {
  let root = @artifacts.path("pages/")
  @fs.mkdir(root, recursive=true, allow_existing=true)
  let manifest = StringBuilder()
  async fn emit(name : String, body : String) -> Unit {
    @fs.write_text(root + name, body)
    manifest.write_string(
      "file /www/\{name} ${OPENLEPUS_BUILD_DIR}/pages/\{name} 0644 0 0\n",
    )
  }
  emit("style.css", @pages.dashboard_css())
  for profile in [@pages.Guest, @pages.Router, @pages.System] {
    for lang in [@ui.ZhCN, @ui.En] {
      emit(profile.filename(lang), profile.html(lang~))
    }
  }
  let base = @fs.read_text("platform/linux/initramfs.list")
  @fs.write_text(root + "initramfs.list", base + "\n" + manifest.to_string())
}
