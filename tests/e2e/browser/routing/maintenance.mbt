///|
async fn install_release(page : @pw.Page, release : String) -> Unit {
  let ext = if option("DIRECT_EFI") != "" { ".olup" } else { ".olst" }
  page.locator("#bundle:enabled").set_input_files(file(release + ext))
  let start = page.evaluate("performance.now()").stringify()
  let response = @async.with_timeout(120000, () => {
    post(page, page.locator("#install:enabled"), "/api/v1/update")
  })
  assert_eq(response.headers()["x-openlepus-code"], "restarting")
  assert_true(response.finished() is None)
  let expression = "performance.getEntriesByName(" +
    Json::string(response.url()).stringify() +
    ",'resource').find(e=>e.initiatorType==='xmlhttprequest'&&e.startTime>=" +
    start +
    ")?.decodedBodySize"
  page.wait_for_function("()=>" + expression, timeout=5000)
  guard page.evaluate(expression) is Number(n, ..) && n > 0.0 else {
    fail("missing update receipt")
  }
  if response.headers().get("content-length") is Some(length) {
    assert_eq(n.to_int(), @string.parse_int(length))
  }
}

///|
async fn write_gate(page : @pw.Page) -> Unit {
  let before = review(page, "restart")
  assert_true(number(before["lan-dnsd"]) > 0L)
  let supervised = [review(page, "manager"), review(page, "network")]
  async fn status(role : String, body : @js.Any) -> Int32 {
    guard request(page, "service/" + role, body) is [Number(code, ..), ..] else {
      fail("invalid restart response")
    }
    code.to_int()
  }
  act("partial")
  if option("DIRECT_EFI") == "" {
    page
    .locator("#maintenance", has_text="设备正在接收镜像")
    .wait_for(timeout=60000)
  }
  let restart = intent(before, "lan-dnsd")
  assert_eq(status("restart", restart), 409)
  for i, role in ["manager", "network"] {
    let previous = supervised[i]
    assert_eq(previous["target"].to_string(), role)
    assert_eq(status(role, previous), 409)
    act(role)
    let current = review(page, role)
    for key in ["owner", "epoch"] {
      assert_eq(json(current[key]), json(previous[key]))
    }
  }
  act("lan-dnsd")
  assert_eq(json(review(page, "restart")), json(before))
  act("cut")
  page.locator("#bundle:enabled").wait_for(state=Attached, timeout=60000)
  @async.with_timeout(10000, () => {
    for ;; {
      let code = status("restart", restart)
      if code != 409 {
        assert_eq(code, 202)
        break
      }
      @async.sleep(100)
    }
  })
}

///|
async fn installed_console(lab : Lab, transition : Bool) -> Unit {
  let page = lab.open()
  act("https")
  page.locator("#wan-link[data-state=up]").wait_for()
  assert_eq(page.locator("#wan-ip").text_content(), Some("192.0.2.2/24"))
  assert_eq(page.locator("#lan-ip").text_content(), Some("10.42.0.1/24"))
  page.locator("#leases", has_text="openlepus-client").wait_for()
  assert_true(page.locator("#leases").inner_text().contains("10.42.0."))
  if !transition {
    return write_gate(page)
  }
  page.locator("#update-toggle").click()
  page.locator("#disk-sample").click()
  page
  .locator(
    "#disk-result",
    has_text=if option("DIRECT_EFI") != "" {
      "已识别系统布局，尚未验证镜像"
    } else {
      "不支持的磁盘布局"
    },
  )
  .wait_for()
  act("seed")
  async fn confirmed(release : String, slot : String) -> Unit {
    install_release(page, release)
    act(if slot == "A" { "trial-a" } else { "trial-b" })
    page.locator("#status[data-state=fresh]").wait_for(timeout=60000)
    let label = release + " · " + slot + " · "
    page
    .locator("#release", has_text=label + "试用中")
    .wait_for(timeout=60000)
    act("relay")
    page.locator("#accept:enabled").click()
    page
    .locator("#release", has_text=label + "已确认")
    .wait_for(timeout=60000)
  }
  confirmed("test-2", "B")
  page.locator("#show-restart:enabled").click()
  page.locator("#do-restart").click()
  page.locator("#status[data-state=stale]").wait_for()
  act("boot-b")
  page.locator("#status[data-state=fresh]").wait_for(timeout=60000)
  page
  .locator("#release", has_text="test-2 · B · 已确认")
  .wait_for(timeout=60000)
  act("production")
  act("relay")
  act("bind")
  let before = review(page, "restart")
  for role in ["lan-dhcpd", "lan-dnsd"] {
    assert_true(number(before[role]) > 0L)
  }
  if !page.locator("#service-restart-refresh").is_visible() {
    page.locator("#diagnostics summary").first().click()
  }
  page.locator("#service-restart-refresh").click()
  page.locator("#service-restart-dhcp:enabled").click()
  page.locator("#service-restart-confirm:enabled").click()
  page
  .locator("#service-restart-feedback", has_text="服务已重启")
  .wait_for()
  let after = review(page, "restart")
  for key in ["owner", "lan-dnsd"] {
    assert_eq(json(after[key]), json(before[key]))
  }
  assert_true(number(after["lan-dhcpd"]) > 0L)
  assert_not_eq(json(after["lan-dhcpd"]), json(before["lan-dhcpd"]))
  act("renew")
  confirmed("test-3", "A")
  act("restored")
}
