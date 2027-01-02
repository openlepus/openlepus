///|
const LAB_SSID = "客厅-Lab"

///|
/// Capture before clicking. A fast response may precede click completion.
async fn post(
  page : @pw.Page,
  button : @pw.Locator,
  path : String,
) -> @pw.Response {
  let mut result = None
  let listener = page.on_response(response => {
    if response.url().has_suffix(path) &&
      response.request().http_method() == "POST" {
      result = Some(response)
    }
  })
  defer listener.dispose()
  button.click()
  @async.with_timeout(30000, () => {
    while result is None {
      @async.sleep(25)
    }
  })
  guard result is Some(response) else { fail("missing response") }
  assert_eq(response.status(), 202)
  response
}

///|
async fn delayed(page : @pw.Page) -> @pw.Route {
  let mut held = None
  ignore(
    page.route(
      "**/api/v1/wireless/confirm",
      route => held = Some(route),
      times=1,
      on_error=msg => println(msg),
    ),
  )
  page.locator("#wifi-confirm").click()
  @async.with_timeout(5000, () => {
    while held is None {
      @async.sleep(25)
    }
  })
  guard held is Some(route) else { fail("missing confirmation") }
  route
}

///|
fn secret() -> String {
  @js.global_this()["crypto"]
  ._call("randomUUID", [])
  .to_string()
  .replace_all(old="-", new="")
}

///|
async fn Lab::wireless(self : Lab, page : @pw.Page, en : @pw.Page) -> Unit {
  let enabled = page.locator("#wifi-enabled")
  let apply = page.locator("#wifi-apply")
  let confirm_button = page.locator("#wifi-confirm")
  let password = page.locator("#wifi-password")
  let result = page.locator("#wifi-result")
  page.locator("#wifi-clients", has_text="已关联").wait_for()
  assert_eq(password.input_value(), "")
  enabled.uncheck()
  apply.click()
  page.locator("#wifi-state", has_text="已停用").wait_for()
  assert_eq(
    page.locator("#wifi-clients").text_content(),
    Some("暂无关联设备"),
  )
  assert_true(confirm_button.is_visible())
  page.locator("#wifi-review").click()
  assert_true(page.locator("#wifi-confirm:focus").is_visible())
  en.locator("#wifi-state", has_text="Disabled").wait_for()
  let jobs : Array[async () -> @pw.Route] = [
    () => delayed(page),
    () => delayed(en),
  ]
  let held = @async.all(jobs[:])
  assert_false(page.locator("#wifi-toggle").is_visible())
  page
  .locator("#wifi-result", has_text="已恢复原无线设置")
  .wait_for(timeout=65000)
  en
  .locator("#wifi-result", has_text="Previous wireless settings restored.")
  .wait_for()
  // The production POST deadline is 15 seconds, shorter than a full trial.
  // Preserve the captured identities, then check device rejection with fresh
  // requests. A cancelled browser request cannot deliver a late UI message.
  for
    (view, route, lang, message) in [
      (page, held[0], "zh-CN", "本次试用已失效"),
      (en, held[1], "en", "This trial has expired."),
    ] {
    let body = route.request().post_data().unwrap()
    route.abort()
    self.localized(
      view,
      "wireless/confirm",
      @js.json_parse(body),
      409,
      "trial_expired",
      lang,
      message,
    )
  }
  page.locator("#wifi-clients", has_text="已关联").wait_for()
  assert_true(enabled.is_checked())
  enabled.uncheck()
  apply.click()
  page.locator("#wifi-state", has_text="已停用").wait_for()
  en.locator("#wifi-state", has_text="Disabled").wait_for()
  en.dispatch_event("html", "hold-ack")
  let saved = post(en, en.locator("#wifi-confirm"), "/wireless/confirm")
  assert_eq(saved.headers().get("x-openlepus-code"), Some("saving"))
  // Playwright reports headers before the probe finishes reading the clone.
  // Keep the original reader blocked until both pages observe the commit.
  en.wait_for_probe("ackCaptured", timeout=10000)
  assert_eq(en.read_global("ackBody"), "Saving…")
  page.locator("#wifi-result", has_text="无线设置已保存").wait_for()
  en.locator("#wifi-result", has_text="Wireless settings saved.").wait_for()
  en.dispatch_event("html", "release-ack")
  en.wait_for_probe("ackWasRead")
  assert_eq(
    en.locator("#wifi-result").text_content(),
    Some("Wireless settings saved."),
  )
  enabled.check()
  page.locator("#wifi-ssid").fill(LAB_SSID)
  password.fill(secret())
  ignore(self.sustained(en, apply~))
  self.wait_for_radio_name(page, "apply")
  page.locator("#wifi-clients", has_text="已关联").wait_for()
  assert_eq(password.input_value(), "")
  let saved_zh = post(page, confirm_button, "/wireless/confirm")
  assert_eq(saved_zh.headers().get("x-openlepus-code"), Some("saving"))
  assert_eq(saved_zh.text(), "正在保存")
  self.wait_for_radio_name(en, "confirm")
  page.locator("#wifi-result", has_text="无线设置已保存").wait_for()
  assert_eq(result.text_content(), Some("无线设置已保存"))
}

///|
async fn Lab::wait_for_radio_name(
  self : Lab,
  page : @pw.Page,
  phase : String,
) -> Unit {
  errdefer @async.protect_from_cancel(() => {
    let fresh = page
      .locator("#status[data-state=fresh]")
      .is_visible()
      .to_string() catch {
        _ => "unknown"
      }
    println("wireless name missing after \{phase} fresh=\{fresh}")
    self.report_wireless(page)
  })
  page.locator("#wifi-name", has_text=LAB_SSID).wait_for()
}
