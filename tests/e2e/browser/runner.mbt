///|
/// A single request/reply pipe to the native server, separate from page traffic.
priv struct Fixture {
  exchange : (String) -> @js_async.Promise[String]
  report : (String) -> Unit
}

///|
async fn Fixture::ask(self : Fixture, command : String) -> String {
  (self.exchange)(command).wait()
}

///|
async fn Fixture::count(self : Fixture, name : String) -> Int32 {
  @string.parse_int(self.ask(name), radix=10)
}

///|
async fn Fixture::act(self : Fixture, command : String) -> Unit {
  assert_eq(self.ask(command), "ok")
}

///|
#export_name("rescueSubscription")
pub fn rescue_subscription(
  url : String,
  lang : String,
  stall : String,
  exchange : (String) -> @js_async.Promise[String],
  report : (String) -> Unit,
  signal : @js_async.AbortSignal,
) -> @js_async.Promise[Unit] {
  @js_async.Promise::from_async(
    () => {
      let browser = @playwright.Engine::Chromium
        .driver()
        .launch(channel="chrome")
      defer @async.protect_from_cancel(() => browser.close())
      let fixture = Fixture::{ exchange, report, }
      match stall {
        "module" => transfer(browser.new_page(), fixture, url)
        "headers" | "snapshot" =>
          reconnect(browser.new_page(service_workers=Block), fixture, url, lang)
        _ => fail("unknown stall")
      }
      assert_eq(
        fixture.count("posts"),
        0,
        msg="recovery never submits a disk check or write",
      )
    },
    abort_signal=signal,
  )
}
