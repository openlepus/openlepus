///|
async fn reservation_lease(lab : Lab) -> Unit {
  let page = lab.admin()
  let initial = lab.reload(page)
  let occupied = client_lease(initial)
  let settings = initial["settings"]
  let fixed = settings["last"].to_string()
  assert_eq(fixed, "10.42.0.150")
  assert_not_eq(occupied, fixed)
  fn candidate(rows : Array[Json]) -> @js.Any {
    changed(settings, { "reservations": Json::array(rows) })
  }
  async fn reject(entries : Array[Json], code : String) {
    guard request(page, "config", candidate(entries))
      is [422, String(actual), ..] else {
      fail("expected reservation rejection")
    }
    assert_eq(actual, code)
  }
  let reservation = entry(fixed)
  if !(control("profile") is ("native" | "dhcp")) {
    reject([reservation], "reservation_unavailable")
    return
  }
  fn pool(available : Int32) -> Json {
    {
      "storage": "Ready",
      "pool": {
        "offered": 0,
        "bound": 1,
        "declined": 0,
        "held": 0,
        "available": Json::number(available.to_double()),
        "total": 51,
      },
    }
  }
  assert_eq(json(initial["dhcp"]), pool(50))
  reject([entry(occupied)], "reservation_conflict")
  reject([entry("10.42.0.99")], "reservation_invalid")
  reject([reservation, entry("10.42.0.149")], "reservation_duplicate")
  reject(
    [reservation, entry(fixed, mac="52:54:00:00:13:02")],
    "reservation_duplicate",
  )
  let unchanged = lab.reload(page)
  assert_eq(json(unchanged["settings"]), json(settings))
  assert_eq(json(unchanged["deadline"]), 0)
  assert_eq(client_lease(unchanged), occupied)
  let saved = candidate([reservation])
  wired_trial(page, saved)
  let trial = lab.reload(page)
  assert_eq(json(trial["settings"]), json(saved))
  submit(page, "confirm", ticket(trial))
  act("committed")
  send("router", "reboot")
  page.locator("#status[data-state=stale]").wait_for()
  expect("router", "^init: ready pid=1$", timeout=240000)
  expect("router", "routing ready")
  page.locator("#status[data-state=fresh]").wait_for(timeout=60000)
  let after = lab.reload(page)
  assert_eq(json(after["settings"]), json(saved))
  assert_eq(json(after["deadline"]), 0)
  assert_eq(client_lease(after), occupied)
  assert_eq(json(after["dhcp"]), pool(49))
  submit(page, "config", settings)
  act("pending")
  page.close()
  act("stop-relay")
  act("borrow")
}

///|
fn entry(ip : String, mac~ : String = "52:54:00:00:13:01") -> Json {
  { "mac": Json::string(mac), "address": Json::string(ip) }
}
