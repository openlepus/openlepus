///|
const PROFILE : String = "release"

///|
test "release host resolves the release dashboard path" {
  assert_eq(
    dashboard_wasm(),
    path("wasm-gc/release/build/openlepus/dashboard/dashboard.wasm"),
  )
}
