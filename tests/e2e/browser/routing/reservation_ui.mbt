///|
async fn reservation_ui(lab : Lab) -> Unit {
  let zh = lab.admin()
  let en = lab.second(zh)
  let before = lab.reload(en)
  let mac = "02:00:00:00:00:ab"
  let saved = "10.42.0.120"
  assert_eq(before["dhcp"]["storage"].to_string(), "Ready")
  assert_eq(before["dhcp"]["pool"]["available"].to_string(), "51")
  let invalid = changed(before["settings"], {
    "reservations": [{ "mac": Json::string(mac), "address": "10.42.0.99" }],
  })
  lab.localized(
    zh, "config", invalid, 422, "reservation_invalid", "zh-CN", "请输入有效的设备 MAC 地址和地址池内的 IP 地址。",
  )
  lab.localized(
    en, "config", invalid, 422, "reservation_invalid", "en", "Enter a valid device MAC address and an IP address in the DHCP pool.",
  )
  async fn pending(page : @pw.Page, address : String?) -> Unit {
    page.locator("#apply:enabled").click()
    expect("router", "^settings pending$")
    for view in [zh, en] {
      view.locator("#confirm:enabled").wait_for()
      assert_true(view.locator("#reservations > button").is_disabled())
      if address is Some(ip) {
        assert_eq(
          view
          .locator(
            "#reservation-list > li:nth-child(1) label:first-child input",
          )
          .input_value(),
          mac,
        )
        assert_eq(
          view
          .locator(
            "#reservation-list > li:nth-child(1) label:nth-child(2) input",
          )
          .input_value(),
          ip,
        )
      } else {
        assert_eq(view.locator("#reservation-list li").count(), 0)
      }
    }
  }
  async fn confirm(page : @pw.Page) -> Unit {
    page.locator("#confirm:enabled").click()
    expect("router", "^settings committed$")
    for view in [zh, en] {
      view.locator("#reservations > button:enabled").wait_for()
    }
  }
  zh.locator("#wired-toggle").click()
  zh.locator("#reservations > button").click()
  zh
  .locator("#reservation-list > li:nth-child(1) label:first-child input")
  .fill(mac)
  zh
  .locator("#reservation-list > li:nth-child(1) label:nth-child(2) input")
  .fill(saved)
  pending(zh, Some(saved))
  confirm(en)
  en
  .locator("#dhcp-status > span:first-child")
  .filter(has_text="50 of 51 available")
  .wait_for()
  zh
  .locator("#dhcp-status > span:first-child")
  .filter(has_text="可用 50 / 51")
  .wait_for()
  en
  .locator("#reservation-list > li:nth-child(1) label:nth-child(2) input")
  .fill("10.42.0.121")
  pending(en, Some("10.42.0.121"))
  expect("router", "^settings restored$", timeout=65000)
  for view in [zh, en] {
    view.locator("#reservations > button:enabled").wait_for()
    assert_eq(
      view
      .locator("#reservation-list > li:nth-child(1) label:nth-child(2) input")
      .input_value(),
      saved,
    )
  }
  en.locator("#reservation-list > li:nth-child(1) > button").click()
  pending(en, None)
  confirm(zh)
  zh
  .locator("#dhcp-status > span:first-child")
  .filter(has_text="可用 51 / 51")
  .wait_for()
  let after = lab.reload(en)
  for field in ["settings", "dhcp"] {
    assert_eq(
      @js.json_stringify(after[field]),
      @js.json_stringify(before[field]),
    )
  }
}
