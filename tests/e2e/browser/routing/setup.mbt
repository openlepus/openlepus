///|
async fn first_setup(lab : Lab, en : Bool) -> Unit {
  let original = control("original")
  let next = "172.22.9.1"
  let confirm = if en { "Confirm and save" } else { "确认保存" }
  async fn start(french : Bool) -> @pw.Page {
    let locale = if french { "fr-FR" } else if en { "en-US" } else { "zh-CN" }
    let page = lab.open(english=en && !french, mobile=true, locale~)
    act("https")
    page.locator("#setup[data-state=ready]").wait_for()
    let english = en && !french
    assert_eq(
      page.locator("html").get_attribute("lang"),
      Some(if english { "en" } else { "zh-CN" }),
    )
    assert_eq(
      page.locator("#setup h2").text_content(),
      Some(if english { "Set up this router" } else { "首次设置" }),
    )
    assert_eq(
      page.locator("#setup-address").text_content(),
      Some("https://" + original + "/"),
    )
    page
  }
  async fn move_lan(page : @pw.Page) -> Unit {
    page.locator("#setup-edit").click()
    let lan = page.locator("#set-lan")
    lan.fill(page.locator("#set-first").input_value())
    page.locator("#apply").click()
    page
    .locator("#result", has_text=if en { "DHCP pool" } else { "地址池" })
    .wait_for()
    assert_true(page.locator("#setup-reconnect").is_hidden())
    lan.fill(next)
    page.locator("#set-first").fill("172.22.9.100")
    page.locator("#set-last").fill("172.22.9.110")
    ignore(post(page, page.locator("#apply"), "/config"))
    act("move")
    page.locator("#setup[data-state=review]").wait_for()
    page.locator("#setup-edit:enabled").click()
    for (field, address) in [("next", next), ("fallback", original)] {
      let url = page.locator("#setup-" + field)
      assert_eq(url.text_content(), Some("https://" + address + "/"))
      assert_eq(url.get_attribute("href"), None)
    }
    assert_eq(page.locator("#confirm").text_content(), Some(confirm))
  }
  async fn finish() -> @pw.Page {
    let page = start(false)
    move_lan(page)
    page.locator("#confirm:enabled").click()
    act("commit")
    page.locator("#setup").wait_for(state=Hidden)
    let saved = lab.reload(page)
    assert_eq(saved["settings"]["lan"].to_string(), next)
    assert_eq(number(saved["deadline"]), 0L)
    assert_true(page.locator("#setup").is_hidden())
    page
  }
  async fn reject(page : @pw.Page, session : @js.Any) -> Unit {
    let result = request(
      page,
      "restart",
      @js.from_entries([("restart", session)]),
    )
    if session.to_string() == "" {
      assert_true(result is [422, "restart_invalid", ..])
    } else {
      assert_true(result is [409, "check_trial", ..])
    }
  }
  if en {
    start(true).close()
  }
  let interrupted = start(false)
  move_lan(interrupted)
  let before = lab.reload(interrupted)
  assert_true(
    number(before["deadline"]) > 0L && !@js.is_null(before["trial_id"]),
  )
  assert_true(interrupted.locator("#show-restart").is_disabled())
  reject(interrupted, before["boot_session"])
  let document = interrupted.evaluate("performance.timeOrigin")
  interrupted.locator("#language").click()
  assert_eq(interrupted.evaluate("performance.timeOrigin"), document)
  assert_eq(
    interrupted.locator("#confirm").text_content(),
    Some(if en { "确认保存" } else { "Confirm and save" }),
  )
  interrupted
  .locator(if en { "html[lang=zh-CN]" } else { "html[lang=en]" })
  .wait_for()
  let after = lab.reload(interrupted)
  for key in ["trial_id", "deadline"] {
    assert_eq(json(before[key]), json(after[key]))
  }
  assert_eq(after["settings"]["lan"].to_string(), next)
  interrupted.close()
  act("restore")
  let configured = finish()
  let observer = lab.open(english=!en, mobile=true)
  observer.locator("#show-restart:enabled").wait_for(state=Attached)
  configured.locator("#diagnostics summary").first().click()
  configured.locator("#age-gateway_ping[data-state=fresh]").wait_for()
  let gateway = configured
    .locator("#check-gateway_ping")
    .text_content()
    .unwrap()
  let down = if en { "No gateway reply" } else { "网关无响应" }
  assert_true(
    gateway.contains(down) ||
    gateway.contains(if en { "Gateway unknown" } else { "网关状态未知" }),
  )
  if gateway == down {
    assert_true(
      configured
      .locator("#diagnostic-alert")
      .text_content()
      .unwrap()
      .contains("WAN"),
    )
  }
  assert_true(
    configured.locator("#diagnostics").inner_text().contains("Web Rescue"),
  )
  reject(configured, @js.any(""))
  let requests = []
  for view in [configured, observer] {
    ignore(
      view.on_request(r => {
        if r.url().has_suffix("/restart") {
          requests.push(r.post_data().unwrap_or(""))
        }
      }),
    )
  }
  configured.locator("#open-system").click()
  configured.locator("#show-restart:enabled").click()
  configured.locator("#do-restart").click()
  configured
  .locator(
    "#restart-result[data-state=observed]",
    has_text=if en { "Device restarted" } else { "设备已重新启动" },
  )
  .wait_for(timeout=150000)
  observer
  .locator(
    "#restart-result[data-state=new-boot]",
    has_text=if en {
      "检测到新的系统启动"
    } else {
      "New boot detected"
    },
  )
  .wait_for(timeout=150000)
  assert_eq(requests.length(), 1)
  assert_eq(@json.parse(requests[0]), {
    "restart": json(before["boot_session"]),
  })
  observer.close()
  assert_true(configured.locator("#diagnostics[open]").is_visible())
  assert_eq(configured.locator("#set-lan").input_value(), next)
  reject(configured, before["boot_session"])
  configured.locator("#show-reset").click()
  configured.locator("#reset-text").fill("RESET")
  configured.locator("#do-reset").click()
  act("reset")
  configured.close()
  act("factory")
  finish().close()
}
