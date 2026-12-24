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
  let diagnostics = @fs.read_binary(root + "/diagnostics.js")
  let observer = @fs.read_binary(
    @artifacts.path(
      "wasm-gc/release/build/openlepus/dashboard/diagnostics/diagnostics.wasm",
    ),
  )
  guard diagnostics.length() <= MAX_BODY_BYTES &&
    observer.length() <= MAX_BODY_BYTES else {
    fail("diagnostics asset too large")
  }
  println("let diagnostics : Bytes = \{diagnostics}")
  println("let observer : Bytes = \{observer}")
  // Diagnostics and recovery share the host FFI, including read-only pages.
  let bridge = @fs.read_binary(root + @assets.TRANSFER_PATH)
  guard bridge.length() <= MAX_BODY_BYTES else {
    fail("browser FFI asset too large")
  }
  println("let bridge : Bytes = \{bridge}")
  if writable {
    let wasm = @fs.read_binary(
      @artifacts.path(
        "wasm-gc/release/build/openlepus/dashboard/recovery/recovery.wasm",
      ),
    )
    guard wasm.length() <= MAX_BODY_BYTES else { fail("asset too large") }
    println("let wasm : Bytes = \{wasm}")
  }
  let logo = @fs.read_binary(root + @assets.MARK_PATH)
  guard logo.length() <= MAX_BODY_BYTES else { fail("logo too large") }
  println("let logo : Bytes = \{logo}")
  fn render(state : @rescue.Media) -> String raise {
    let zh = @utf8.encode(@pages.rescue_page(ZhCN, state, writable~, platform~))
    let en = @utf8.encode(@pages.rescue_page(En, state, writable~, platform~))
    guard zh.length() <= MAX_BODY_BYTES && en.length() <= MAX_BODY_BYTES else {
      fail("page too large")
    }
    "if english { \{en} } else { \{zh} }"
  }
  if !platform.block_io() {
    println(
      "fn page(_status : @rescue.Media, english : Bool) -> Bytes { \{render(Unavailable)} }",
    )
    return
  }
  println(
    "fn page(status : @rescue.Media, english : Bool) -> Bytes { match status {",
  )
  // These nullary constructors appear only in generated MoonBit source.
  // The firmware build type-checks the match and rejects missing cases.
  for state in @rescue.Media::all() {
    println("  \{@debug.to_string(state)} => \{render(state)}")
  }
  println("} }")
}
