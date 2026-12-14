///|
fn slot() -> String? {
  guard @env.get_env_var("OPENLEPUS_ROLE") == Some("router") else {
    return None
  }
  match @env.get_env_var("OPENLEPUS_SLOT") {
    Some("A") => Some("A")
    Some("B") => Some("B")
    Some("R") => Some("R")
    _ => None
  }
}

///|
async fn trial_boot() -> Bool {
  @env.get_env_var("OPENLEPUS_TRY") == Some("1") &&
  !@fs.exists("/run/confirmed")
}

///|
fn valid_package(data : Bytes) -> Bool {
  guard data.length() >= 1024 &&
    data[512:514] == b"MZ"[:] &&
    @rescue.Bundle::update(data[:512].to_owned(), data.length() + 256)
    is Some(_) else {
    return false
  }
  true
}

///|
// Linux ARM64 and x86-64 use 64-bit off_t. A block device does not
// support the regular-file cursor used by async/fs FileView.
#borrow(path)
extern "C" fn open_disk(path : Bytes, flags : Int32) -> Int32 = "open"

///|
extern "C" fn close_disk(fd : Int32) -> Int32 = "close"

///|
extern "C" fn flush_disk(fd : Int32) -> Int32 = "fsync"

///|
#borrow(buf)
extern "C" fn write_at(
  fd : Int32,
  buf : Bytes,
  size : Int64,
  offset : Int64,
) -> Int64 = "pwrite"

///|
#borrow(buf)
extern "C" fn read_at(
  fd : Int32,
  buf : FixedArray[Byte],
  size : Int64,
  offset : Int64,
) -> Int64 = "pread"

///|
fn store(disk : Int32, offset : Int64, data : Bytes) -> Unit raise {
  let size = data.length().to_int64()
  guard write_at(disk, data, size, offset) == size && flush_disk(disk) == 0 else {
    fail("device write")
  }
  let buf = FixedArray::make(data.length(), b'\x00')
  guard read_at(disk, buf, size, offset) == size &&
    Bytes::from_array(buf[:]) == data else {
    fail("device readback")
  }
}

///|
fn record(disk : Int32, sector : Int32, name : String) -> Unit raise {
  store(
    disk,
    (sector * 512).to_int64(),
    @utf8.encode(name + "OK!") + Bytes::make(508, b'\x00'),
  )
}

///|
async fn legacy_upload(conn : @http.ServerConnection) -> Bytes? {
  let buf = @buffer.Buffer()
  while conn.read() is Some(chunk) {
    guard buf.length() + chunk.length() <= 48 * 1024 * 1024 else { return None }
    buf.write_bytesview(chunk)
  }
  guard buf.length() > 256 else { return None }
  let bundle = buf.to_bytes()
  @fs.write_binary("/run/update.sig", bundle[:256], permission=0o600)
  @fs.write_binary("/run/update.bin", bundle[256:], permission=0o600)
  defer {
    @fs.remove("/run/update.sig")
    @fs.remove("/run/update.bin")
  }
  let result = @process.run(
    "/usr/bin/openssl",
    [
      "dgst", "-sha256", "-verify", "/etc/update.pub", "-signature", "/run/update.sig",
      "/run/update.bin",
    ],
    stdout=Collect,
    stderr=Collect,
  )
  if result.exit_code != 0 {
    return None
  }
  Some(bundle[256:].to_owned())
}

///|
async fn update(
  req : @http.RequestHeader,
  conn : @http.ServerConnection,
  address : @socket.Addr,
  current : String,
) -> Unit {
  let reset = req.path == "/api/v1/reset"
  let confirm = req.path == "/api/v1/update/confirm"
  guard local_origin(req, address) &&
    @fs.realpath("/proc/1/exe") == "/init" &&
    req.headers.get("Content-Type") ==
    Some(
      if confirm || reset {
        "application/json"
      } else {
        "application/octet-stream"
      },
    ) else {
    return reply(req, conn, 403, "local_only")
  }
  guard !writing.val else { return reply(req, conn, 409, "busy") }
  writing.val = true
  defer {
    writing.val = false
  }
  let (deadline, settings) = active_settings()
  guard req.headers.get("X-Admin-Address") == Some(settings.lan) &&
    deadline == 0 &&
    !@fs.exists("/run/trial") &&
    !@fs.exists("/run/wifi/request") &&
    !@fs.exists("/run/restarting") &&
    confirm == trial_boot() else {
    return reply(req, conn, 409, "check_trial")
  }
  if reset {
    let input = @async.with_timeout(4000, () => {
      let buf = @buffer.Buffer()
      while conn.read() is Some(chunk) {
        if buf.length() + chunk.length() > 7 {
          return false
        }
        buf.write_bytesview(chunk)
      }
      buf.to_bytes() == b"\"RESET\""
    })
    guard input else { return reply(req, conn, 422, "reset_token") }
    @fs.write_text("/state/reset", "yes", permission=0o600)
    @fs.write_text("/run/restarting", "yes")
    return reply(req, conn, 202, "resetting")
  }
  let disk = open_disk(b"/dev/vda\x00", 0x80002) // O_CLOEXEC | O_RDWR
  guard disk >= 0 else { fail("system disk unavailable") }
  defer ignore(close_disk(disk))
  if confirm {
    guard @string.parse_int(
        @fs.read_text("/proc/uptime").before(".").unwrap(),
        radix=10,
      ) <
      90 else {
      return reply(req, conn, 409, "update_expired")
    }
    record(disk, 8, current)
    @fs.write_text("/run/confirmed", "yes")
    return reply(req, conn, 202, "update_confirmed")
  }
  guard @model.WirelessStatus::decode(@fs.read_text("/run/wifi/status")).deadline ==
    0 else {
    return reply(req, conn, 409, "wifi_pending")
  }
  if @env.get_env_var("OPENLEPUS_BOOT") == Some("uboot") {
    let next = if current == "A" { "B" } else { "A" }
    let accepted = @async.with_timeout(120000, () => {
      let ok = stream_update(req, conn, disk, current, next)
      if !ok {
        // Finish the rejected request without retaining the remaining body.
        while conn.read() is Some(_) {

        }
      }
      ok
    })
    guard accepted else { return reply(req, conn, 422, "update_invalid") }
    record(disk, 9, next)
    @fs.write_text("/run/restarting", "yes")
    return reply(req, conn, 202, "restarting")
  }
  guard @async.with_timeout(120000, () => legacy_upload(conn)) is Some(data) &&
    valid_package(data) else {
    return reply(req, conn, 422, "update_invalid")
  }
  // A manually requested rescue must preserve the last confirmed slot too.
  let active = if current == "R" {
    let buf = FixedArray::make(4, b'\x00')
    guard read_at(disk, buf, 4L, 4096L) == 4L else {
      fail("missing boot record")
    }
    let tag = Bytes::from_array(buf[:])
    if tag == b"BOK!" {
      "B"
    } else {
      if tag != b"AOK!" {
        record(disk, 8, "A")
      }
      "A"
    }
  } else {
    current
  }
  let next = if active == "A" { "B" } else { "A" }
  let offset = (if next == "B" { 97L } else { 49L }) * 1048576L
  // Do not publish the one-shot boot record before a durable, exact readback.
  println("update: writing inactive slot")
  store(disk, offset, data)
  record(disk, 9, next)
  @fs.write_text("/run/restarting", "yes")
  reply(req, conn, 202, "restarting")
}

///|
fn update_card(lang : @model.Locale) -> Html {
  div("card ports leases settings", [
    div("row", [
      network_heading(
        lang.text("update"),
        "M4 16v4h16v-4 M12 16V4 M6 10l6-6 6 6",
      ),
      el(Span, attrs=[Id("release")], [Text(lang.text("version_loading"))]),
      editor_toggle(lang, "update", lang.text("update")),
    ]),
    el(Div, attrs=[Id("update-editor"), Class("editor")], [
      el(Span, attrs=[Id("update-hint")], [Text(lang.text("update_info"))]),
      image_picker(lang),
      div("actions", [
        el(Button, attrs=[Id("install"), Type("button")], [
          Text(lang.text("install")),
        ]),
        el(Button, attrs=[Id("accept"), Type("button")], [
          Text(lang.text("accept")),
        ]),
      ]),
      div("actions", [
        el(Button, attrs=[Id("show-reset"), Type("button")], [
          Text(lang.text("reset")),
        ]),
        el(Span, attrs=[Id("update-result"), Role("status")], []),
      ]),
      el(Div, attrs=[Id("reset-form"), Class("editor")], [
        el(Label, [
          Text(lang.text("reset_info")),
          Void(Input, [Id("reset-text"), Type("text")]),
        ]),
        div("actions", [
          el(Button, attrs=[Id("do-reset"), Type("button")], [
            Text(lang.text("erase")),
          ]),
          el(Button, attrs=[Id("cancel-reset"), Type("button")], [
            Text(lang.text("cancel")),
          ]),
        ]),
      ]),
    ]),
  ])
}

///|
fn image_picker(lang : @model.Locale) -> Html {
  div("transfer", [
    el(Label, attrs=[Class("file-picker")], [
      el(Span, attrs=[Id("filename")], [Text(lang.text("choose_file"))]),
      Void(Input, [
        Type("file"),
        Id("bundle"),
        Required,
        AriaLabel(lang.text("bundle")),
      ]),
    ]),
    el(Span, attrs=[Id("image-info")], []),
    el(
      Progress,
      attrs=[
        Id("upload-progress"),
        Hidden,
        AriaLabel(if lang == En { "Upload" } else { "上传进度" }),
      ],
      [],
    ),
  ])
}
