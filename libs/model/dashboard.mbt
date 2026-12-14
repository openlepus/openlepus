///|
/// Available history windows in seconds, default first. The Native view
/// and Wasm-GC interactions must agree on the button IDs and selection.
pub fn trend_windows_seconds() -> Array[Int32] {
  [60, 300, 900]
}
