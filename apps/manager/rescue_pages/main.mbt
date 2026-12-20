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
  let diagnostics = @fs.read_binary("apps/dashboard/public/diagnostics.js")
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
  if writable {
    let bridge = @fs.read_binary("apps/dashboard/public/transfer.js")
    let wasm = @fs.read_binary(
      @artifacts.path(
        "wasm-gc/release/build/openlepus/dashboard/recovery/recovery.wasm",
      ),
    )
    guard wasm.length() <= MAX_BODY_BYTES && bridge.length() <= MAX_BODY_BYTES else {
      fail("asset too large")
    }
    println("let bridge : Bytes = \{bridge}")
    println("let wasm : Bytes = \{wasm}")
  }
  let logo = @fs.read_binary("apps/dashboard/public/mark.webp")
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
