///|
async fn Lab::forms(self : Lab, page : @pw.Page, en : @pw.Page) -> Unit {
  let state = self.reload(en)
  let settings = state["settings"]
  guard @js.array_from(state["leases"])
    .filter(l => @js.equal(l["name"], @js.any("openlepus-client")))
    .get(0)
    is Some(client) else {
    fail("missing client lease")
  }
  let incomplete = changed(settings, {})
  incomplete["wan_mode"] = @js.undefined()
  self.localized(
    page, "config", incomplete, 400, "settings_format", "zh-CN", "请检查设置字段及格式",
  )
  self.localized(
    en, "config", incomplete, 400, "settings_format", "en", "Check the settings fields and format.",
  )
  let lan = json(settings["lan"])
  let cases : Array[(Json, String, String, String)] = [
    (
      { "wan_prefix": 26, "gateway": "192.0.2.65" },
      "wan_gateway",
      "网关须为外网子网内的另一个可用地址",
      "Use a different host address in the WAN subnet for the gateway.",
    ),
    (
      { "wan": "10.42.0.201", "wan_prefix": 28, "gateway": "10.42.0.193" },
      "network_overlap",
      "外网、局域网和无线子网不能重叠",
      "WAN, LAN and wireless subnets must not overlap.",
    ),
    (
      { "wan": "10.43.0.6", "wan_prefix": 29, "gateway": "10.43.0.5" },
      "network_overlap",
      "外网、局域网和无线子网不能重叠",
      "WAN, LAN and wireless subnets must not overlap.",
    ),
    (
      { "resolver": lan },
      "resolver_invalid",
      "请使用可通过外网访问的上游 DNS 地址",
      "Use an upstream DNS address reachable through the WAN.",
    ),
    (
      { "lan": "10.42.0.254", "first": lan, "last": lan },
      "pool_conflict",
      "地址池不能包含管理地址",
      "The DHCP pool cannot include the management address.",
    ),
    (
      {
        "lan": json(client["address"]),
        "first": "10.42.0.20",
        "last": "10.42.0.29",
      },
      "lease_conflict",
      "管理地址与已分配的租约冲突",
      "The management address conflicts with an active lease.",
    ),
  ]
  for (delta, code, zh, english) in cases {
    self.localized(
      page,
      "config",
      changed(settings, delta),
      422,
      code,
      "zh-CN",
      zh,
    )
    self.localized(
      en,
      "config",
      changed(settings, delta),
      422,
      code,
      "en",
      english,
    )
  }
  let invalid = changed(settings, { "first": lan, "last": "10.42.0.8" })
  self.localized(
    page,
    "wireless",
    changed(@js.new_object(), { "enabled": true, "ssid": "", "password": "" }),
    422,
    "ssid_invalid",
    "zh-CN",
    "网络名称须为 1 至 32 个 UTF-8 字节，不能包含控制字符",
  )
  for
    (view, lang, conflict, password, expired) in [
      (
        page, "zh-CN", "地址池不能包含管理地址", "密码须为 8 至 63 个可打印的英文字符，不含双引号或反斜杠",
        "本次试用已失效",
      ),
      (
        en, "en", "The DHCP pool cannot include the management address.", "Use 8–63 printable ASCII characters without double quotes or backslashes.",
        "This trial has expired.",
      ),
    ] {
    self.localized(
      view, "config", invalid, 422, "pool_conflict", lang, conflict,
    )
    self.localized(
      view,
      "wireless",
      changed(@js.new_object(), {
        "enabled": true,
        "ssid": "demo",
        "password": "short",
      }),
      422,
      "password_invalid",
      lang,
      password,
    )
    self.localized(
      view,
      "confirm",
      @js.any(0),
      409,
      "trial_expired",
      lang,
      expired,
    )
    view.locator("#wired-toggle").click()
    let first = invalid["first"].to_string()
    view.locator("#set-first").fill(first)
    for _ in 0..<2 {
      view.locator("#language").click()
      assert_eq(view.locator("#set-first").input_value(), first)
    }
    view.locator("#apply").click()
    assert_eq(view.locator("#result").text_content(), Some(conflict))
    view.locator("#wired-toggle").click()
    view.locator("#wifi-toggle").click()
    view.locator("#wifi-password").fill("short")
    view.locator("#wifi-apply").click()
    assert_eq(view.locator("#wifi-result").text_content(), Some(password))
    view.locator("#wifi-password").fill("")
    @runner.check_width(view)
  }
  let out = @env.get_env_var("OPENLEPUS_BUILD_DIR").unwrap()
  en.scroll_to(0, 0)
  ignore(en.screenshot(path=out + "/wireless-en.png", full_page=true))
  en.set_viewport_size(width=1280, height=800)
  @runner.check_width(en)
  ignore(en.screenshot(path=out + "/desktop-en.png", full_page=true))
  en.set_viewport_size(width=390, height=844)
}

///|
async fn mobile(page : @pw.Page) -> Unit {
  page.locator("#leases", has_text="openlepus-client").wait_for()
  // Only the native DNS worker publishes counters for each subnet.
  if dual() {
    page.locator("#dns-wired-local").wait_for()
    page.locator("#dns-wireless-local").wait_for()
  }
  page.locator("#wifi-clients", has_text="已关联").wait_for()
  @async.with_timeout(30000, () => {
    while @string.parse_int(
            page
            .locator("#traffic-plot")
            .get_attribute("data-points")
            .unwrap_or("0"),
          ) <
          2 {
      @async.sleep(50)
    }
  })
  for id in ["download-line", "upload-line"] {
    assert_true(
      !page.locator("#" + id).get_attribute("d").unwrap_or("").is_empty(),
    )
  }
  async fn rect(id : String) -> @pw.LocatorBoundingBoxResult {
    guard page.locator("#" + id).bounding_box() is Some(box) else {
      fail("missing " + id)
    }
    box
  }
  for width in [320, 390, 640, 800] {
    page.set_viewport_size(width~, height=844)
    page.scroll_to(0, 0)
    let gutter = rect("leases").x()
    // Measure both controls before Playwright can scroll an editor into view.
    for id in ["wired-toggle", "wifi-toggle"] {
      let box = rect(id)
      assert_true(
        box.width() >= 44 &&
        box.height() >= 44 &&
        box.x() >= 0 &&
        box.x() + box.width() <= width.to_double() &&
        box.y() >= 0 &&
        box.y() + box.height() <= 844,
        msg="\{id} at \{width}: \{box.x()},\{box.y()} \{box.width()}x\{box.height()}",
      )
    }
    @runner.check_width(page)
    assert_eq(rect("wan-ip").y(), rect("lan-ip").y())
    assert_true(
      gutter <= 16 &&
      gutter == rect("traffic-plot").x() &&
      rect("theme").width() >= 44,
      msg="layout at \{width}",
    )
    for name in ["wifi", "wired"] {
      let button = page.locator("#" + name + "-toggle")
      let editor = page.locator("#" + name + "-editor")
      assert_false(editor.is_visible())
      button.click()
      assert_eq(button.get_attribute("aria-expanded"), Some("true"))
      assert_true(editor.is_visible())
      @runner.check_width(page)
      button.click()
      assert_eq(button.get_attribute("aria-expanded"), Some("false"))
    }
  }
  page.set_viewport_size(width=390, height=844)
  page.locator("#total[data-bytes]").wait_for(state=Attached)
  page.locator("#resources summary").click()
  assert_true(page.locator("#total").is_hidden())
}
