///|
async test "proc reader rejects invalid allocation bounds" {
  for limit in [-1, 2097153] {
    let failed = try {
      ignore(read_text("/proc/self/status", limit~))
      false
    } catch {
      _ => true
    }
    assert_true(failed)
  }
}
