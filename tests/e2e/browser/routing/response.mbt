///|
/// Page state, SSE and Playwright response callbacks have independent delivery.
/// Await the callback, then let the caller assert its actual HTTP status.
async fn response_status(read : () -> Int32, timeout~ : Int32 = 10000) -> Int32 {
  @async.with_timeout(timeout, () => {
    for ;; {
      let status = read()
      if status != 0 {
        break status
      }
      @async.sleep(10)
    }
  })
}
