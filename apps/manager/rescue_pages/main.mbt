///|
async fn main {
  let writable = @env.get_env_var("OPENLEPUS_RECOVERY_UI") == Some("1")
  if writable {
    let bridge = @fs.read_binary("apps/dashboard/public/transfer.js")
    let wasm = @fs.read_binary(
      "_build/wasm-gc/release/build/openlepus/dashboard/recovery/recovery.wasm",
    )
    guard wasm.length() < 16000 && bridge.length() < 16000 else {
      fail("asset too large")
    }
    println("let bridge : Bytes = \{bridge}")
    println("let wasm : Bytes = \{wasm}")
  }
  let logo = @fs.read_binary("apps/dashboard/public/mark.webp")
  println("let logo : Bytes = \{logo}")
  println(
    "fn page(status : @rescue.Media, english : Bool) -> Bytes { match status {",
  )
  let states : Array[(@rescue.Media, String)] = [
    (Missing, "Missing"),
    (Unverified, "Unverified"),
    (Blank, "Blank"),
    (Incomplete, "Incomplete"),
    (Unsupported, "Unsupported"),
    (Damaged, "Damaged"),
    (Recognized, "Recognized"),
    (Unreadable, "Unreadable"),
    (Multiple, "Multiple"),
  ]
  for pair in states {
    let zh = @utf8.encode(@dashboard.rescue_page(ZhCN, pair.0, writable~))
    let en = @utf8.encode(@dashboard.rescue_page(En, pair.0, writable~))
    println("  \{pair.1} => if english { \{en} } else { \{zh} }")
  }
  println("} }")
}
