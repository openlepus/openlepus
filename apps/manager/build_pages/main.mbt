///|
/// Run on the build host. Publish the file list last so packaging and the
/// runtime use exactly the same names for every guest profile and locale.
async fn main {
  let live = @env.get_env_var("OPENLEPUS_LIVE_PAGES")
  let root = live
    .map(dir => dir + "/pages/")
    .unwrap_or(@artifacts.path("pages/"))
  @fs.mkdir(root, recursive=true, allow_existing=true)
  let paths : Map[String, String] = Map([])
  for name in ["/icons.svg", "/gateway.webp", "/mark.webp"] {
    paths[name] = @artifacts.versioned(
      name,
      @fs.read_binary("apps/dashboard/public" + name),
    )
  }
  // Resolve leaf URLs before fingerprinting scripts and styles.
  fn link_assets(source : String) {
    let mut output = source
    for path, url in paths {
      output = output.replace_all(old=path, new=url)
    }
    output
  }
  let script = link_assets(@scripts.dashboard())
  @fs.write_text(root + "app.js", script)
  paths["/app.js"] = @artifacts.versioned("/app.js", @utf8.encode(script))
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
  let (pages, css) = @pages.dashboard_assets(live=live is Some(_))
  let sheet = link_assets(css)
  emit("style.css", sheet, true)
  paths["/style.css"] = @artifacts.versioned("/style.css", @utf8.encode(sheet))
  // Both languages must signal the same revision after a language switch.
  let revisions : Map[String, String] = Map([])
  for (profile, _, source) in pages {
    let key = profile.filename(En)
    revisions[key] = revisions.get(key).unwrap_or("") +
      @artifacts.fingerprint(@utf8.encode(link_assets(source)))
  }
  for item in pages {
    let (profile, lang, source) = item
    let revision = @artifacts.fingerprint(
      @utf8.encode(revisions[profile.filename(En)]),
    )
    let html = @artifacts.stamp(link_assets(source), revision)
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
