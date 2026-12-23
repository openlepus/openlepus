///|
fn check_writes(posts : Int32) -> Unit raise {
  assert_eq(posts, 0, msg="recovery never submits a disk check or write")
}

///|
#export_name("rescueReconnect")
pub fn rescue_reconnect(
  url : String,
  signal : @js_async.AbortSignal,
  lang : String,
  posts : () -> Int32,
  requests : () -> Int32,
  disconnect : () -> Unit,
  retired : () -> Bool,
  diagnostic : (String) -> Unit,
) -> @js_async.Promise[Unit] {
  @js_async.Promise::from_async(
    () => {
      let browser = @playwright.Engine::Chromium
        .driver()
        .launch(channel="chrome")
      defer @async.protect_from_cancel(() => browser.close())
      let fixture = StreamFixture::{
        posts,
        requests,
        disconnect,
        retired,
        diagnostic,
      }
      reconnect(browser.new_page(service_workers=Block), fixture, url, lang)
      check_writes(posts())
    },
    abort_signal=signal,
  )
}

///|
#export_name("rescueTransfer")
pub fn rescue_transfer(
  url : String,
  signal : @js_async.AbortSignal,
  posts : () -> Int32,
  loads : () -> Int32,
  send : (String) -> Unit,
) -> @js_async.Promise[Unit] {
  @js_async.Promise::from_async(
    () => {
      let browser = @playwright.Engine::Chromium
        .driver()
        .launch(channel="chrome")
      defer @async.protect_from_cancel(() => browser.close())
      transfer(browser.new_page(), loads, send, url)
      check_writes(posts())
    },
    abort_signal=signal,
  )
}
