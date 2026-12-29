///|
async test "Linux dashboard subscribes, survives outages and reloads offline" {
  @runner.browser(recovery, timeout=60000)
}

///|
async test "SSE streams isolate readers and reject invalid selections" {
  @runner.browser(readers)
}

///|
async test "language selection survives reload and reconnection without affecting another browser" {
  @runner.browser(languages, timeout=60000)
}

///|
async test "HTTP/1.1 SSE subscriptions share a connection and recover across eight same-origin tabs" {
  @runner.browser(tabs, timeout=60000)
}

///|
async test "HTTP replies keep stable codes and localize only the text" {
  @runner.service(localized_errors)
}
