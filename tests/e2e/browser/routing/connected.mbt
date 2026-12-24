///|
async fn Lab::connect(self : Lab, shared~ : Bool = false) -> @pw.Page {
  let page = self.admin(radio=true, shared~)
  expect("upstream", "upstream ready, WAN management denied")
  for
    text in [
      "simulated radios ready", "station mismatch rejected", "station associated",
      "station DHCP ready", "station management denied", "station source=192.0.2.2",
    ] {
    expect("router", text)
  }
  expect("client", translated)
  page.locator("#wan-link[data-state=up]").wait_for()
  assert_eq(page.locator("#wan-ip").text_content(), Some("192.0.2.2/24"))
  assert_eq(page.locator("#lan-ip").text_content(), Some("10.42.0.1/24"))
  page.locator("#leases", has_text="openlepus-client").wait_for()
  assert_true(page.locator("#leases").inner_text().contains("10.42.0."))
  page
}

///|
async fn connected(lab : Lab, storage : Bool) -> Unit {
  let page = lab.connect()
  if storage {
    faults(lab, "router", page)
  } else {
    resilience(lab, "router", page)
  }
}

///|
async fn request(
  page : @pw.Page,
  path : String,
  body : @js.Any,
  lang~ : String = "en",
) -> Json {
  let args = @js.json_stringify(
    @js.from_entries([
      ("path", @js.any(path)),
      ("body", body),
      ("lang", @js.any(lang)),
    ]),
  )
  page.evaluate("window.routingPost(" + args + ")")
}

///|
async fn Lab::localized(
  self : Lab,
  page : @pw.Page,
  path : String,
  body : @js.Any,
  status : Int32,
  code : String,
  lang : String,
  message : String,
) -> Unit {
  ignore(self)
  let expected : Json = [
    Json::number(status.to_double()),
    Json::string(code),
    Json::string(lang),
    Json::empty_object(),
    Json::string(message),
  ]
  assert_eq(request(page, path, body, lang~), expected)
}

///|
async fn faults(lab : Lab, router : String, page : @pw.Page) -> Unit {
  println("storage: open second dashboard")
  let en = lab.second(page)
  async fn inject(fault : String) -> Unit {
    send(router, "store-" + fault)
    expect(router, "^init: store-" + fault + "$")
  }
  async fn visible(
    kind : String,
    status : String,
    zh : String,
    english : String,
  ) -> Unit {
    for (view, label) in [(page, zh), (en, english)] {
      view
      .locator("#storage[data-" + kind + "=" + status + "]", has_text=label)
      .wait_for(timeout=65000)
      assert_eq(
        view.locator("#controller").get_attribute("data-state"),
        Some("current"),
      )
      assert_eq(
        view.locator("#status").get_attribute("data-state"),
        Some("fresh"),
      )
      assert_eq(
        view.evaluate("document.documentElement.scrollWidth <= innerWidth"),
        true,
      )
    }
  }
  async fn trial(last : String) -> Unit {
    page.locator("#set-last").fill(last)
    page.locator("#apply").click()
    expect(router, "^settings pending$")
    page.locator("#confirm:enabled").wait_for()
  }
  page.locator("#wired-toggle").click()
  println("storage: reject wired settings write")
  inject("write")
  trial("10.42.0.160")
  let pending = lab.reload(en)
  page.locator("#confirm").click()
  visible("wired", "write_failed", "保存失败", "could not be saved")
  let failed = lab.reload(en)
  assert_eq(json(failed["storage"]["wired"]), "write_failed")
  assert_true(
    @string.parse_int64(failed["deadline"].to_string()) > 0L &&
    @js.equal(failed["deadline"], pending["deadline"]),
  )
  lab.localized(
    en,
    "wireless",
    @js.from_entries([
      ("enabled", @js.any(false)),
      ("ssid", @js.any("test")),
      ("password", @js.any("")),
    ]),
    503,
    "storage_unavailable",
    "en",
    "Settings storage unavailable. Try again later.",
  )
  println("storage: hold wired settings sync")
  inject("sync")
  page.locator("#confirm").click()
  visible(
    "wired", "sync_pending", "尚未完成写入", "have not finished saving",
  )
  assert_true(page.locator("#confirm").is_disabled())
  assert_true(en.locator("#wifi-apply").is_disabled())
  lab.localized(
    page,
    "config",
    failed["settings"],
    503,
    "storage_unavailable",
    "zh-CN",
    "设置存储暂不可用，请稍后重试。",
  )
  println("storage: observe one subscription during pending sync")
  let syncing = lab.sustained(en, history=true)
  assert_eq(json(syncing["deadline"]), json(pending["deadline"]))
  assert_eq(json(syncing["storage"]["wired"]), "sync_pending")
  expect("client", translated)
  inject("clear")
  expect(router, "^settings committed$")
  page.locator("#apply:enabled").wait_for()
  println("storage: reload confirmed settings")
  let durable = lab.reload(en)
  assert_eq(json(durable["settings"]["last"]), "10.42.0.160")
  assert_eq(json(durable["deadline"]), 0)
  page.locator("#wifi-toggle").click()
  page.locator("#wifi-ssid").fill("Storage-Lab")
  page.locator("#wifi-password").fill(secret())
  page.locator("#wifi-apply").click()
  page.locator("#wifi-confirm:enabled").click()
  page.locator("#wifi-result", has_text="无线设置已保存").wait_for()
  println("storage: reject wireless settings write")
  inject("rename")
  page.locator("#wifi-enabled").uncheck()
  page.locator("#wifi-apply").click()
  page.locator("#wifi-confirm:enabled").click()
  visible("wireless", "write_failed", "保存失败", "could not be saved")
  println("storage: reject wireless settings restore")
  inject("restore")
  visible("wireless", "restore_failed", "恢复失败", "could not be restored")
  assert_true(page.locator("#apply").is_disabled())
  inject("clear")
  page.locator("#wifi-clients", has_text="已关联").wait_for()
  page.locator("#apply:enabled").wait_for()
  inject("sync")
  trial("10.42.0.170")
  page.locator("#confirm").click()
  visible(
    "wired", "sync_pending", "尚未完成写入", "have not finished saving",
  )
  println("storage: reboot with a pending sync")
  send(router, "reboot")
  expect(router, "init: ready pid=1", timeout=240000)
  expect(router, "routing ready")
  expect(router, "station DHCP ready")
  // The independent client can still be installing a different lease and
  // replacing its TLS relay after the router and station are ready. Finish
  // that handoff before asking a new document to load its bootstrap assets.
  let last = durable["settings"]["last"]
    .to_string()
    .split(".")
    .to_array()
    .last()
    .unwrap()
    .to_owned()
  println("storage: checkpoint wired client lease and relay")
  ignore(control("client\nrenew\nfalse\n" + last))
  page.locator("#wifi-clients", has_text="已关联").wait_for()
  visible("wired", "restored", "已恢复", "restored to the last confirmed")
  println("storage: reload recovered settings")
  let recovered = lab.reload(en)
  assert_eq(json(recovered["deadline"]), 0)
  assert_eq(json(recovered["settings"]), json(durable["settings"]))
  assert_eq(json(recovered["wireless"]["ssid"]), "Storage-Lab")
  assert_eq(json(recovered["wireless"]["deadline"]), 0)
  expect("client", translated)
}

///|
async fn resilience(lab : Lab, router : String, page : @pw.Page) -> Unit {
  let upstream = "upstream"
  let client = "client"
  let initial = page.locator("#lan-flow").text_content()
  let draft = "10.42.0.117"
  // Change the DOM without firing input events so a renderer overwrite remains observable.
  ignore(page.evaluate("document.getElementById('set-first').value='\{draft}'"))
  @async.with_timeout(30000, () => {
    while page.locator("#lan-flow").text_content() == initial {
      @async.sleep(50)
    }
  })
  assert_eq(page.locator("#set-first").input_value(), draft)
  send(router, "restart")
  expect(router, "status=143")
  page.locator("#status[data-state=stale]").wait_for()
  for id in ["apply", "confirm", "wifi-apply", "wifi-confirm"] {
    assert_true(page.locator("#" + id).is_disabled())
  }
  expect("client", translated)
  expect(router, "init: started pid=")
  page.locator("#status[data-state=fresh]").wait_for()
  assert_true(page.locator("#apply").is_enabled())
  assert_eq(page.locator("#set-first").input_value(), draft)
  expect("client", translated)
  mobile(page)
  let en = lab.second(page)
  lab.origin_outage(page, en, upstream, client)
  lab.stalled(page, en, router, client)
  lab.forms(page, en)
  lab.wireless(page, en)
  page.set_viewport_size(width=1280, height=800)
  lab.settings(page, router, client, en)
  page.locator("#wifi-name", has_text="客厅-Lab").wait_for()
  page.locator("#wifi-clients", has_text="已关联").wait_for()
  let out = @env.get_env_var("OPENLEPUS_BUILD_DIR").unwrap()
  ignore(page.screenshot(path=out + "/router.png", full_page=true))
  send(upstream, "poweroff")
  page.locator("#wan-link[data-state=down]").wait_for()
  ignore(page.reload())
  page.locator("html[lang=zh-CN] #wan-link[data-state=down]").wait_for()
  let other = lab.second(page)
  assert_eq(page.locator("#wan-link").text_content(), Some("网关无响应"))
  for view in [other, page] {
    assert_eq(view.locator("#wifi-name").text_content(), Some("客厅-Lab"))
  }
  assert_eq(other.locator("#wan-link").text_content(), Some("No gateway reply"))
  assert_true(other.locator("#apply").is_enabled())
  assert_eq(
    other.locator("#controller").get_attribute("data-state"),
    Some("current"),
  )
  assert_eq(
    other.evaluate("document.documentElement.scrollWidth <= innerWidth"),
    true,
  )
  ignore(other.screenshot(path=out + "/network.png", full_page=true))
  page.locator("#wifi-toggle").click()
  page.locator("#wifi-enabled").uncheck()
  let mut status = None
  let sub = page.on_response(r => {
    if r.url().has_suffix("/wireless") {
      status = Some(r.status())
    }
  })
  page.locator("#wifi-apply").click()
  @async.with_timeout(30000, () => {
    while status is None {
      @async.sleep(25)
    }
  })
  sub.dispose()
  assert_eq(status, Some(202))
  other.locator("#wifi-confirm:enabled").wait_for()
  let down = lab.reload(other)
  let radio = down["wireless"]
  assert_true(@string.parse_int64(radio["deadline"].to_string()) > 0L)
  assert_eq(json(radio["enabled"]), false)
  assert_eq(json(down["evidence"]["radio"]["state"]), "Disabled")
  assert_eq(json(radio["stations"]), [])
  let ping = down["evidence"]["gateway_ping"]
  assert_eq(json(ping["result"]), "NoReply")
  let age = @string.parse_int64(down["evidence"]["sampled_at"].to_string()) -
    @string.parse_int64(ping["at"].to_string())
  assert_true(age >= 0L && age < 6L)
  assert_eq(json(down["evidence"]["internet"]), "Unverified")
  assert_eq(json(down["online"]), false)
  send(router, "stop-owner")
  let owner = read(router, "^init: stop-owner pid=").split("=").to_array()[1].to_owned()
  ignore(@string.parse_int(owner))
  expect(router, "^init: reaped pid=" + owner + " status=143$")
  expect(router, "^routing ready ")
  expect(router, "^station DHCP ready$")
  page.locator("#wifi-clients", has_text="已关联").wait_for()
  let restored = lab.reload(other)
  assert_eq(json(restored["controller"]), "Current")
  assert_eq(json(restored["wireless"]["ssid"]), "客厅-Lab")
  assert_eq(json(restored["wireless"]["enabled"]), true)
  assert_eq(json(restored["wireless"]["deadline"]), 0)
  assert_true(@js.is_undefined(restored["wireless"]["trial_id"]))
  assert_eq(json(restored["online"]), false)
  lab.localized(
    other,
    "wireless/confirm",
    @js.from_entries([
      ("deadline", radio["deadline"]),
      ("trial_id", radio["trial_id"]),
    ]),
    409,
    "trial_expired",
    "en",
    "This trial has expired.",
  )
}
