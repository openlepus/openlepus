///|
fn fixture() -> @model.SystemStatus {
  {
    hostname: "openlepus-demo",
    uptime_seconds: 125UL,
    memory_total_bytes: 8589934592UL,
    memory_available_bytes: 6442450944UL,
  }
}

///|
async fn main {
  @dashboard.run(() => fixture())
}
