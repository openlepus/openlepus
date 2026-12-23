///|
/// Each test holds the suite's control channel until teardown finishes.
let slot : @async.Mutex = @async.Mutex()

///|
struct Fixture {
  client : @playwright.APIRequestContext
  address : String
}

///|
pub async fn request(
  client : @playwright.APIRequestContext,
  command : String,
  data? : String,
) -> String {
  guard @env.get_env_var("OPENLEPUS_CONTROL") is Some(url) &&
    @env.get_env_var("OPENLEPUS_TOKEN") is Some(token) else {
    fail("Run browser tests through tools/e2e.mbtx")
  }
  let response = client.fetch(
    url + command,
    http_method="POST",
    data?,
    headers={ "X-Runner": token },
    max_redirects=0,
  )
  defer @async.protect_from_cancel(() => response.dispose())
  assert_eq(response.status(), 200, msg="native fixture command " + command)
  response.text()
}

///|
pub async fn Fixture::ask(self : Fixture, command : String) -> String {
  request(self.client, command)
}

///|
pub async fn Fixture::count(self : Fixture, name : String) -> Int32 {
  @string.parse_int(self.ask(name), radix=10)
}

///|
pub async fn Fixture::act(self : Fixture, command : String) -> Unit {
  assert_eq(self.ask(command), "ok")
}

///|
pub fn Fixture::url(self : Fixture) -> String {
  self.address
}

///|
pub async fn Fixture::stop(self : Fixture) -> Unit {
  self.act("stop")
}

///|
pub async fn Fixture::restart(self : Fixture) -> Unit {
  assert_eq(self.ask("restart"), self.address)
}

///|
pub async fn service(
  run : async (Fixture) -> Unit,
  command~ : String = "start",
  timeout~ : Int32 = 20000,
  control_timeout~ : Int32 = 9000,
) -> Unit {
  slot.acquire()
  defer slot.release()
  let client = @playwright.driver()
    .request()
    .new_context(timeout=control_timeout)
  defer @async.protect_from_cancel(() => client.dispose())
  defer @async.protect_from_cancel(() => {
    assert_eq(request(client, "stop"), "ok")
  })
  @async.with_timeout(timeout, () => {
    let address = request(client, command)
    run({ client, address, })
  })
}

///|
pub async fn browser(
  run : async (Fixture, @playwright.Browser) -> Unit,
  command~ : String = "start",
  timeout~ : Int32 = 20000,
  control_timeout~ : Int32 = 9000,
) -> Unit {
  service(
    fixture => {
      let browser = @playwright.Engine::Chromium
        .driver()
        .launch(channel="chrome")
      defer @async.protect_from_cancel(() => browser.close())
      run(fixture, browser)
    },
    command~,
    timeout~,
    control_timeout~,
  )
}

///|
pub async fn install_dashboard_probe(page : @playwright.Page) -> Unit {
  let script = @playwright.PageAddInitScriptArgScriptRecord::new(
    path=@env.get_env_var("OPENLEPUS_ROOT").unwrap() +
      "/tests/e2e/browser/_build/js/debug/build/dashboard/probe/probe.js",
  )
  ignore(page.add_init_script_full(Record(script)))
}
