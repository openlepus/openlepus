///|
async fn Switch::vlans(self : Switch) -> Unit {
  let prefixes = ["192.0.2.", "192.168.10.", "192.168.20.", "10.30.0."]
  let names = ["openlepus", "office", "sensors", "guest"]
  for i in 1..<=3 {
    let zh = i == 2
    let page = self.open(zh)
    ignore(page.locator("#scope").select_option(i.to_string()))
    page.locator("#enabledScope").check()
    assert_false(page.locator("#manage").is_checked())
    if i == 1 {
      page.locator("#manage").check()
    }
    if i == 3 {
      page.locator("#dns").uncheck()
    }
    for (key, v) in [("lanip", "1"), ("first", "100"), ("last", "199")] {
      page.locator("#" + key).fill(prefixes[i] + v)
    }
    page.locator("#ttl").fill((300 * i).to_string())
    page.locator("#hostname").fill(names[i])
    let size = page.viewport_metrics()
    assert_true(size.body_width.unwrap() <= size.inner_width)
    trial(page)
    finish(page, "#confirm")
    if i != 3 {
      photo(page, if zh { "vlans-zh" } else { "vlans-en" })
    }
    page.close()
  }
  ignore(self.ask("capacity"))
  let page = self.open(false, timeout=10000)
  for slot, prefix in prefixes {
    ignore(page.locator("#scope").select_option(slot.to_string()))
    let rows = page.locator("#leases tr")
    rows.nth(99).wait_for(state=Attached)
    assert_eq(rows.count(), 100)
    assert_eq(rows.nth(99).locator("td").first().inner_text(), prefix + "199")
  }
  page.close()
}
