///|
async fn Switch::interrupt(self : Switch, fault : Bool) -> Unit {
  let page = self.open(fault)
  page.locator("#socket2").click()
  page.locator("#enabled").check()
  page.locator("#save").click()
  page.locator("#confirm:enabled").wait_for()
  if fault {
    page.locator("#confirm").click()
    page
    .get_by_text("保存失败，请重试或回滚。", exact=true)
    .wait_for(timeout=6000)
  }
  page.close()
}

///|
async fn Switch::ports(self : Switch, zh : Bool) -> Unit {
  let lang = if zh { "zh" } else { "en" }
  let page = self.open(zh, timeout=6000)
  let errors = []
  let mut writes = 0
  ignore(page.on_request(r => if r.http_method() == "POST" { writes += 1 }))
  ignore(page.on_page_error(e => errors.push(e)))
  page.locator("#save:enabled").wait_for()
  assert_eq(
    page.locator("h1").inner_text(),
    if zh {
      "交换机"
    } else {
      "Switch"
    },
  )
  let size = page.viewport_metrics()
  assert_true(size.body_width.unwrap() <= size.inner_width)
  let frames = page.locator("#traffic tr:first-child td:first-of-type")
  let start = @string.parse_int(frames.inner_text())
  async fn apply() -> Unit {
    page.locator("#save").click()
    page.locator("#confirm").click()
    page
    .get_by_text(
      if zh {
        "已保存到 Flash"
      } else {
        "Saved to flash"
      },
      exact=true,
    )
    .wait_for()
  }
  async fn select(n : Int32) -> Unit {
    page.locator("#socket" + n.to_string()).click()
  }
  let pvid = page.locator("#pvid")
  pvid.fill("77")
  page.locator("#save").click()
  page.locator("#confirm:enabled").wait_for()
  ignore(self.ask("none"))
  photo(page, "trial-" + lang, panel=false)
  page.locator("#cancel").click()
  page.locator("#save:enabled").wait_for()
  assert_eq(pvid.input_value(), "1")
  ignore(self.ask("all"))
  let invalid = writes
  pvid.fill("4095")
  page.locator("#save").click()
  page.locator("#note:not(:empty)").wait_for()
  assert_eq(writes, invalid)
  pvid.fill("10")
  @async.sleep(1300)
  assert_eq(pvid.input_value(), "10")
  apply()
  ignore(self.ask("none"))
  select(2)
  pvid.fill("10")
  apply()
  select(5)
  ignore(page.locator("#mode").select_option("t"))
  pvid.fill("0")
  page.locator("#tags").fill("10, 20")
  apply()
  ignore(self.ask("vlan"))
  page.get_by_text("02:00:00:00:00:2a", exact=true).wait_for()
  assert_eq(page.locator("#matrix tr").count(), 3)
  assert_eq(page.locator("#traffic tr").count(), 5)
  @async.with_timeout(6000, () => {
    while @string.parse_int(frames.inner_text()) != start + 4 {
      @async.sleep(50)
    }
  })
  assert_eq(
    page.locator("#matrix tr:nth-child(2) td:last-child").inner_text(),
    "T",
  )
  photo(page, lang, panel=false)
  for p in [1, 2] {
    select(p)
    page.locator("#isolated").check()
    apply()
  }
  ignore(self.ask("isolated"))
  select(1)
  page.locator("#enabled").uncheck()
  apply()
  ignore(self.ask("none"))
  for p in [1, 2, 5] {
    select(p)
    ignore(page.locator("#mode").select_option("a"))
    pvid.fill("1")
    page.locator("#isolated").uncheck()
    page.locator("#enabled").check()
    apply()
  }
  ignore(self.ask("all"))
  pvid.fill("19")
  let before = writes
  page.context().set_offline(true)
  page.locator("#save:disabled").wait_for()
  page.locator("#health i").wait_for(state=Detached)
  page.context().set_offline(false)
  page.locator("#save:enabled").wait_for()
  assert_eq(pvid.input_value(), "19")
  assert_eq(writes, before)
  ignore(self.ask("all"))
  ignore(self.ask("conflict"))
  page.locator("#save").click()
  page
  .get_by_text(
    if zh {
      "请重新载入端口配置再编辑。"
    } else {
      "Reload this port before editing again."
    },
    exact=true,
  )
  .wait_for()
  page.locator("#reset").click()
  assert_eq(pvid.input_value(), "1")
  assert_eq(errors, [])
  page.close()
}
