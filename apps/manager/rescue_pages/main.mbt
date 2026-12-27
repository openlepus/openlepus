///|
/// Leave room for the HTTP header inside lwIP's 16 KiB TCP_SND_BUF.
const MAX_BODY_BYTES = 16000

///|
async fn main {
  let writable = @env.get_env_var("OPENLEPUS_RECOVERY_UI") == Some("1")
  let platform : @rescue.Platform = match
    @env.get_env_var("OPENLEPUS_RESCUE_PLATFORM") {
    Some("uboot") => StandaloneUBoot
    Some("uefi") | None => Uefi
    _ => fail("unknown Rescue platform")
  }
  guard !writable || platform.block_io() else {
    fail("no block I/O for recovery")
  }
  println("let platform : @rescue.Platform = \{@debug.to_string(platform)}")
  // Emit fixed byte strings so both firmware targets can compare the
  // parser's borrowed path and reply without encoding text at runtime.
  println("const MARK_PATH : Bytes = \{@utf8.encode(@assets.MARK_PATH)}")
  println(
    "const TRANSFER_PATH : Bytes = \{@utf8.encode(@assets.TRANSFER_PATH)}",
  )
  let mark_header = @utf8.encode(
    "HTTP/1.0 200 OK\r\nContent-Type: \{@assets.WEBP}\r\nConnection: close\r\n\r\n",
  )
  let script_header = @utf8.encode(
    "HTTP/1.0 200 OK\r\nContent-Type: \{@assets.JAVASCRIPT}\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n",
  )
  println("const MARK_HEADER : Bytes = \{mark_header}")
  println("const SCRIPT_HEADER : Bytes = \{script_header}")
  let root = "apps/dashboard/public"
  fn path(name : String) -> String {
    @artifacts.path(
      "wasm-gc/release/build/openlepus/dashboard/" + name + "/" + name + ".wasm",
    )
  }
  let observer = @scripts.optimize(@fs.read_binary(path("diagnostics")))
  let children = if writable {
    [@scripts.optimize(@fs.read_binary(path("recovery")))]
  } else {
    []
  }
  let diagnostics = @utf8.encode(@scripts.adapter(observer, children~))
  guard diagnostics.length() <= MAX_BODY_BYTES &&
    observer.length() <= MAX_BODY_BYTES else {
    fail("diagnostics asset too large")
  }
  println("let diagnostics : Bytes = \{diagnostics}")
  println("let observer : Bytes = \{observer}")
  // Diagnostics and recovery share the host FFI, including read-only pages.
  let bridge = @utf8.encode(@scripts.runtime())
  guard bridge.length() <= MAX_BODY_BYTES else {
    fail("browser FFI asset too large")
  }
  // Host probes compare the exact bytes embedded in this firmware build.
  @fs.write_binary(@artifacts.path("rescue-transfer.js"), bridge)
  println("let bridge : Bytes = \{bridge}")
  if writable {
    let wasm = children[0]
    guard wasm.length() <= MAX_BODY_BYTES else { fail("asset too large") }
    println("let wasm : Bytes = \{wasm}")
  }
  let logo = @fs.read_binary(root + @assets.MARK_PATH)
  guard logo.length() <= MAX_BODY_BYTES else { fail("logo too large") }
  println("let logo : Bytes = \{logo}")
  let states = if platform.block_io() {
    @rescue.Media::all()
  } else {
    [@rescue.Media::Unavailable]
  }
  let zh = states.map(state => {
    @utf8.encode(@pages.rescue_page(ZhCN, state, writable~, platform~))
  })
  let en = states.map(state => {
    @utf8.encode(@pages.rescue_page(En, state, writable~, platform~))
  })
  for body in zh + en {
    guard body.length() <= MAX_BODY_BYTES else { fail("page too large") }
  }
  if !platform.block_io() {
    println(
      "fn emit_page(_status : @rescue.Media, english : Bool) -> Unit { emit_part(if english { \{en[0]} } else { \{zh[0]} }) }",
    )
    return
  }
  // Store the shared markup once per locale. Both slices go straight into
  // the same transmit buffer, without a firmware heap allocation.
  let zh_prefix = common_prefix(zh)
  let en_prefix = common_prefix(en)
  println("fn emit_page(status : @rescue.Media, english : Bool) -> Unit {")
  println("  emit_part(if english { \{en_prefix} } else { \{zh_prefix} })")
  println("  emit_part(match status {")
  for i, state in states {
    let en_tail = en[i][en_prefix.length():].to_owned()
    let zh_tail = zh[i][zh_prefix.length():].to_owned()
    println(
      "    \{@debug.to_string(state)} => if english { \{en_tail} } else { \{zh_tail} }",
    )
  }
  println("  }) }")
}

///|
fn common_prefix(pages : Array[Bytes]) -> Bytes {
  guard pages.get(0) is Some(first) else { return b"" }
  let mut n = first.length()
  for page in pages {
    let mut i = 0
    while i < n && i < page.length() && page[i] == first[i] {
      i += 1
    }
    n = i
  }
  first[:n].to_owned()
}
