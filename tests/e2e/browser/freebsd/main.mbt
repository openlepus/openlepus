///|
async fn main {
  let dir = @env.args().last().unwrap() + "/"
  let chrome = @env.get_env_var("CHROME")
  let browser = @pw.driver()
    .chromium()
    .launch(executable_path?=chrome, args=[
      "--disable-background-networking", "--no-proxy-server",
    ])
  defer @async.protect_from_cancel(() => browser.close())
  let client = @pw.driver().request().new_context(timeout=60000)
  defer @async.protect_from_cancel(() => client.dispose())
  async fn action(name : String) -> Unit {
    ignore(@runner.request(client, "freebsd", data=name))
  }
  fn ip(n : String) -> String {
    "10." + n + ".0.1"
  }
  let mut active : @pw.Page? = None
  errdefer @async.protect_from_cancel(() => {
    if active is Some(page) && !page.is_closed() {
      println(page.url())
      ignore(page.screenshot(path=dir + "failure.png", full_page=true))
    }
  })
  async fn shot(page : @pw.Page, tag : String) -> Unit {
    println(
      tag +
      " " +
      page.url() +
      " " +
      page.locator("#set-lan").input_value() +
      " " +
      page.locator("#result").text_content().unwrap_or(""),
    )
    ignore(
      page
      .locator("#wired-editor")
      .screenshot(path=dir + tag + ".png", timeout=3000),
    )
    ignore(page.screenshot(path=dir + tag + "-all.png", full_page=true))
  }
  async fn visit(n : String, pending : Bool, locale : String) -> @pw.Page {
    let page = browser.new_page(ignore_https_errors=true, locale~)
    active = Some(page)
    page.set_default_timeout(24000)
    ignore(page.on_page_error(e => println(e)))
    ignore(
      page.on_response(r => {
        if r.url().contains("/api/") || r.status() >= 400 {
          println(r.status().to_string() + " " + r.url())
        }
      }),
    )
    let response = page
      .goto_full("https://" + ip(n), wait_until=Domcontentloaded)
      .unwrap()
    assert_eq(response.status(), 200)
    assert_true(response.header_value("www-authenticate") is None)
    assert_eq(
      page.evaluate(
        "performance.getEntriesByType('navigation')[0].nextHopProtocol",
      ),
      "h2",
    )
    page.locator("#lan-ip").filter(has_text=ip(n) + "/24").wait_for()
    let toggle = page.locator("#wired-toggle")
    if toggle.get_attribute("aria-expanded") != Some("true") {
      toggle.click()
    }
    page
    .locator(if pending { "#confirm:enabled" } else { "#apply:enabled" })
    .wait_for()
    for (name, suffix) in [("lan", ""), ("first", "00"), ("last", "50")] {
      assert_eq(page.locator("#set-" + name).input_value(), ip(n) + suffix)
    }
    shot(
      page,
      "visit" + n + (if pending { "trial" } else { "stable" }) + locale,
    )
    page
  }
  async fn accepted(page : @pw.Page, button : String, path : String) -> Unit {
    let mut status = 0
    ignore(page.on_response(r => if r.url() == path { status = r.status() }))
    page.locator("#" + button + ":enabled").click()
    @async.with_timeout(24000, () => {
      while status == 0 {
        @async.sleep(25)
      }
    })
    assert_eq(status, 202)
  }
  async fn submit(page : @pw.Page, from : String, n : String) -> Unit {
    for (name, suffix) in [("lan", ""), ("first", "00"), ("last", "50")] {
      page.locator("#set-" + name).fill(ip(n) + suffix)
    }
    accepted(page, "apply", "https://" + ip(from) + "/api/v1/config")
    page.close()
    @async.sleep(1800)
    action("renew " + n + " trial" + n)
  }
  action("renew 42 baseline")
  submit(visit("42", false, "zh-CN"), "42", "43")
  action("stop 43")
  action("renew 43 mgrdown43")
  action("restart")
  let trial = visit("43", true, "zh-CN")
  accepted(trial, "confirm", "https://" + ip("43") + "/api/v1/confirm")
  trial.locator("#apply:enabled").wait_for()
  shot(trial, "confirmed43")
  submit(trial, "43", "44")
  action("stop 44")
  action("renew 44 mgrdown44")
  @async.sleep(31000)
  action("status")
  action("renew 43 rollbackWithoutManager")
  action("verify")
  action("restart")
  let page = visit("43", false, "en-US")
  let current = page.url()
  let mut docs = 0
  ignore(page.on_request(r => if r.resource_type() == "document" { docs += 1 }))
  action("stop 43")
  @async.sleep(3000)
  let mut resumed = false
  ignore(
    page.on_response(r => {
      if r.url().has_suffix("/api/v1/events") && r.status() == 200 {
        resumed = true
      }
    }),
  )
  action("restart")
  @async.with_timeout(35000, () => {
    while !resumed {
      @async.sleep(25)
    }
  })
  page.locator("#apply:enabled").wait_for()
  assert_eq(page.url(), current)
  assert_eq(docs, 0)
  shot(page, "reconnected")
}
