///|
struct Switch {
  browser : @pw.Browser
  client : @pw.APIRequestContext
  url : String
}

///|
async fn Switch::ask(self : Switch, name : String) -> String {
  @runner.request(self.client, "switch", data=name)
}

///|
async fn Switch::open(
  self : Switch,
  zh : Bool,
  timeout~ : Int32 = 9000,
) -> @pw.Page {
  let page = self.browser.new_page(
    viewport=Record(
      @pw.BrowserNewPageOptionViewportRecord::new(
        width=if zh { 360 } else { 1340 },
        height=if zh { 800 } else { 940 },
      ),
    ),
  )
  page.set_default_timeout(timeout)
  ignore(page.goto(self.url + "/?lang=" + (if zh { "zh" } else { "en" })))
  page
}

///|
async fn photo(page : @pw.Page, name : String, panel~ : Bool = true) -> Unit {
  if @env.get_env_var("SWITCH_SCREENSHOTS") is Some(dir) {
    let path = dir + "/" + name + ".png"
    if panel {
      ignore(page.locator("#network").screenshot(path~))
    } else {
      ignore(page.screenshot(path~, full_page=true))
    }
  }
}

///|
async fn trial(page : @pw.Page) -> Unit {
  page.locator("#netapply").click()
  page.locator("#confirm").wait_for()
}

///|
async fn finish(page : @pw.Page, button : String) -> Unit {
  page.locator(button).click()
  page.locator("#confirm").wait_for(state=Hidden)
}

///|
async fn Switch::network(self : Switch) -> Unit {
  let wasm = @hex.decode(self.ask("wasm"))
  assert_true(
    @js.global_this()["WebAssembly"]
    ._call("validate", [@js.any(@pw.JsValue::from_bytes(wasm))])
    .cast(),
  )
  let page = self.open(true, timeout=6500)
  ignore(page.on_page_error(e => println(e)))
  page.locator("#lanip").wait_for()
  assert_eq(page.locator("#lanip").input_value(), "192.0.2.1")
  page.locator("#lanip").fill("192.0.2.102")
  page.locator("#netapply").click()
  page.locator("#netnote:not(:empty)").wait_for()
  assert_false(page.locator("#confirm").is_visible())
  for
    (key, v) in [
      ("lanip", "192.0.2.9"),
      ("first", "192.0.2.120"),
      ("last", "192.0.2.123"),
      ("hostname", "edge"),
      ("ttl", "90"),
    ] {
    page.locator("#" + key).fill(v)
  }
  photo(page, "network-zh")
  trial(page)
  ignore(self.ask("trial"))
  page.locator("#confirm").click()
  page.get_by_text("已保存到 Flash", exact=true).wait_for()
  page.close()
  let assigned = self.ask("restart")
  let settings = self.open(false, timeout=7000)
  settings
  .locator("#leases")
  .get_by_text("192.0.2." + assigned, exact=true)
  .wait_for()
  assert_eq(settings.locator("#hostname").input_value(), "edge")
  assert_eq(settings.locator("#ttl").input_value(), "90")
  photo(settings, "network-en")
  settings.locator("#dns").uncheck()
  settings.locator("#dhcp").uncheck()
  trial(settings)
  ignore(self.ask("disabled"))
  finish(settings, "#cancel")
  ignore(self.ask("restored"))
  settings.locator("#autoip").check()
  trial(settings)
  ignore(self.ask("auto"))
  settings.get_by_text("VLAN 1 · 192.0.2.77", exact=true).wait_for()
  ignore(self.ask("leased"))
  finish(settings, "#cancel")
  ignore(self.ask("static"))
  settings.locator("#lanvid").fill("10")
  trial(settings)
  settings.close()
}

///|
async fn main {
  guard @env.args() is [.., scenario, url] else {
    fail("use the Native switch fixture")
  }
  let browser = @pw.driver().chromium().launch(channel="chrome")
  defer @async.protect_from_cancel(() => browser.close())
  let client = @pw.driver().request().new_context(timeout=120000)
  defer @async.protect_from_cancel(() => client.dispose())
  let sw : Switch = { browser, client, url, }
  match scenario {
    "network" => sw.network()
    "vlans" => sw.vlans()
    "ports" =>
      for zh in [false, true] {
        sw.ports(zh)
      }
    "abandon" | "interrupt" => sw.interrupt(scenario == "interrupt")
    _ => fail(scenario)
  }
}
