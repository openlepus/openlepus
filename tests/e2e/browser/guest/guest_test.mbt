///|
async fn count(page : @pw.Page, key : String) -> Int32 {
  guard page.read_global(key) is Number(n, ..) else {
    fail("invalid observation count")
  }
  n.to_int()
}

///|
async fn check_readings(
  fixture : @runner.Fixture,
  page : @pw.Page,
  before : Int32,
) -> Unit {
  let total = fixture.ask("memory")
  @async.with_timeout(20000, () => {
    while count(page, "guestSnapshots") <= before {
      @async.sleep(50)
    }
  })
  guard page.read_global("guestSnapshot")
    is {
      "system.hostname": "openlepus-virt",
      "system.memory": { "total_bytes": String(bytes), .. },
      ..
    } else {
    fail("invalid guest snapshot")
  }
  assert_eq(bytes, total)
  page.locator("#status[data-state=fresh]").wait_for()
  assert_eq(page.locator("#hostname").inner_text(), "openlepus-virt")
  let memory = page.locator("#total")
  assert_eq(memory.get_attribute("data-bytes"), Some(total))
  let hundredths = (@string.parse_int(total) / 1024 * 100 + 512) / 1024
  let fraction = (hundredths % 100).to_string()
  let digits = if fraction.length() == 1 { "0" + fraction } else { fraction }
  assert_eq(memory.inner_text(), "\{hundredths/100}.\{digits} MiB")
  let updates = count(page, "guestUpdates")
  async fn uptime() -> Int32 {
    @string.parse_int(
      page.locator("#uptime").get_attribute("data-seconds").unwrap(),
    )
  }
  let previous = uptime()
  @async.with_timeout(20000, () => {
    while uptime() <= previous {
      @async.sleep(50)
    }
  })
  assert_true(count(page, "guestUpdates") > updates)
}

///|
async test "Chrome keeps the same document across ARM64 service and guest restarts" {
  @runner.browser(
    (fixture, browser) => {
      let page = browser.new_page(locale="zh-CN", service_workers=Block)
      defer @async.protect_from_cancel(() => page.close())
      page.set_default_timeout(20000)
      let mut navigations = 0
      ignore(
        page.on_frame_navigated(frame => {
          if frame.parent_frame() is None {
            navigations += 1
          }
        }),
      )
      @runner.install_probe(page, "dashboard")
      ignore(page.goto(fixture.url() + "#guest"))
      check_readings(fixture, page, 0)
      assert_eq(navigations, 1)
      if @env.get_env_var("OPENLEPUS_GUEST_RAM") == Some("512") {
        fixture.act("restart")
        page.locator("#status[data-state=stale]").wait_for()
        assert_true(page.locator("#feedback").inner_text().contains("过期"))
        assert_eq(page.locator("#hostname").inner_text(), "openlepus-virt")
        let first = count(page, "guestSnapshots")
        fixture.act("replacement")
        check_readings(fixture, page, first)
        assert_eq(navigations, 1)
        let second = count(page, "guestSnapshots")
        fixture.act("reboot")
        check_readings(fixture, page, second)
        assert_eq(navigations, 1)
      }
      fixture.act("poweroff")
    },
    timeout=180000,
    control_timeout=90000,
  )
}
