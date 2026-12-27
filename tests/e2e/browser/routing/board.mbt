///|
async fn unavailable(page : @pw.Page) -> Unit {
  for path in ["update", "update/confirm"] {
    let body = if path == "update" {
      @js.any("invalid")
    } else {
      @js.json_parse("{}")
    }
    assert_eq(request(page, path, body), [405, Json::null()])
  }
}

///|
async fn board_lan(lab : Lab, saved : Bool) -> Unit {
  let page = lab.admin(english=saved)
  assert_eq(page.locator("#bundle, #update-review").count(), 0)
  unavailable(page)
  let sub = lab.subscription(page)
  let net = sub.data["network.status"]
  let settings = @js.json_parse(option("INITIAL"))
  let last = "10.42.0.160"
  if saved {
    settings["last"] = @js.any(last)
  }
  assert_eq(json(net["controller"]), "Current")
  assert_eq(json(net["deadline"]), 0)
  assert_eq(json(net["storage"]["wired"]), "ready")
  assert_eq(json(net["settings"]), json(settings))
  assert_eq(json(net["dhcp"]["storage"]), "Ready")
  assert_eq(json(net["dhcp"]["pool"]["bound"]), 1)
  assert_eq(json(net["leases"]["length"]), 1)
  let lease = net["leases"]["0"]
  for
    (key, value) in [
      ("name", "Desk"),
      ("address", option("ADDRESS")),
      ("mac", "52:54:00:00:13:0a"),
    ] {
    assert_eq(lease[key].to_string(), value)
    page.locator("#leases", has_text=value).wait_for()
  }
  assert_true(
    number(lease["expires"]) > number(net["evidence"]["wired_dhcp_epoch"]),
  )
  page
  .locator(
    "#dns-wired-local",
    has_text=if saved { "Local service ready" } else { "本地服务就绪" },
  )
  .wait_for()
  assert_eq(page.locator("#lease-count").text_content(), Some("1"))
  let reader = lab.readers.last().unwrap().1
  page.locator("#wired-toggle").click()
  let editor = reader.next(history=true)
  page.locator("#apply:enabled").wait_for()
  assert_true(sub.feed.closed && !editor.closed)
  assert_eq(
    page.locator("#set-last").input_value(),
    settings["last"].to_string(),
  )
  if saved {
    return
  }
  settings["last"] = @js.any(last)
  page.locator("#set-last").fill(last)
  page.locator("#apply:enabled").click()
  page.locator("#confirm:enabled").wait_for()
  let stream = reader.next()
  assert_true(editor.closed && !stream.closed)
  let snapshot = observe(stream, 30000, f => f["type"].to_string() == "snapshot")
  fn pending(f : @js.Any) -> Bool raise {
    let state = frame_network(f)
    !@js.is_undefined(state) &&
    !@js.is_undefined(state["deadline"]) &&
    number(state["deadline"]) > 0
  }
  let trial = frame_network(
    if pending(snapshot) {
      snapshot
    } else {
      observe(stream, 30000, pending)
    },
  )
  assert_false(@js.is_undefined(trial["trial_id"]))
  assert_eq(json(trial["settings"]), json(settings))
  page.locator("#confirm:enabled").click()
  let result = frame_network(
    observe(stream, 30000, f => {
      let state = frame_network(f)
      f["type"].to_string() == "update" &&
      !@js.is_undefined(state) &&
      state["deadline"].to_string() == "0" &&
      state["settings"]["last"].to_string() == last &&
      state["storage"]["wired"].to_string() == "ready" &&
      @js.is_undefined(state["wired_request"])
    }),
  )
  assert_true(@js.is_undefined(result["trial_id"]))
  assert_eq(json(result["settings"]), json(settings))
  page.locator("#apply:enabled").wait_for()
}

///|
async fn board_operations(lab : Lab, english : Bool) -> Unit {
  let page = lab.open(english~, mobile=true)
  let before = lab.reload(page)
  assert_eq(before["boot_session"].to_string().length(), 36)
  for key in ["slot", "release"] {
    assert_true(@js.is_undefined(before[key]) || @js.is_null(before[key]))
  }
  let label = option("LABEL")
  let title = (if english { "Build " } else { "构建版本 " }) + label
  assert_eq(before["tf_build"].to_string(), label)
  let release = page.locator("#release", has_text=title)
  release.wait_for(state=Attached)
  unavailable(page)
  assert_true(request(page, "reset", @js.any("RESET")) is [422, ..])
  assert_eq(page.locator("#install,#bundle").count(), 0)
  let original = before["settings"]["last"].to_string()
  let octets = original.split(".").map(x => x.to_owned()).to_array()
  octets[3] = (@string.parse_int(octets[3]) - 1).to_string()
  let changed = octets.join(".")
  async fn rejected(net : @js.Any) -> Unit {
    let boot = net["boot_session"]
    assert_true(
      request(page, "restart", @js.from_entries([("restart", boot)]))
      is [409, ..],
    )
    assert_true(
      request(
        page,
        "reset",
        @js.from_entries([("reset", @js.any("RESET")), ("boot", boot)]),
      )
      is [409, ..],
    )
  }
  page.locator("#wired-toggle").click()
  ignore(lab.readers.last().unwrap().1.next(history=true))
  page.locator("#apply:enabled").wait_for()
  page.locator("#set-last").fill(changed)
  assert_eq(page.locator("#set-last").input_value(), changed)
  page.locator("#apply:enabled").click()
  page.locator("#confirm:enabled").wait_for()
  rejected(before)
  page.locator("#confirm:enabled").click()
  page.locator("#apply:enabled").wait_for()
  let mut writes = 0
  let listener = page.on_request(req => {
    if req.url().has_suffix("/api/v1/reset") ||
      req.url().has_suffix("/api/v1/restart") {
      writes += 1
    }
  })
  defer listener.dispose()
  for action in ["restart", "reset"] {
    let net = lab.reload(page)
    page.locator("#diagnostics summary").first().click()
    release.wait_for()
    @runner.check_width(page)
    page.locator("#open-system").click()
    page.locator("#show-" + action + ":enabled").click()
    if action == "reset" {
      page.locator("#reset-text").fill("RESET")
    }
    let count = writes
    act("arm")
    page.locator("#do-" + action).click()
    act(action)
    page.locator("#restart-result[data-state=observed]").wait_for(timeout=60000)
    assert_eq(writes, count + 1)
    let current = lab.reload(page)
    assert_not_eq(json(current["boot_session"]), json(net["boot_session"]))
    assert_eq(current["tf_build"].to_string(), label)
    release.wait_for(state=Attached)
    assert_eq(
      current["settings"]["last"].to_string(),
      if action == "restart" {
        changed
      } else {
        original
      },
    )
    rejected(net)
  }
}

///|
async fn reservations(lab : Lab, restore : Bool) -> Unit {
  let page = lab.open(english=restore, mobile=true)
  let before = lab.reload(page)
  let mac = "52:54:00:00:13:01"
  let fixed = "10.42.0.150"
  let editor = page.locator("#wired-toggle")
  let address = page.locator(
    "#reservation-list > li:nth-child(1) label:nth-child(2) input",
  )
  let device = page.locator(
    "#reservation-list > li:nth-child(1) label:first-child input",
  )
  if restore {
    let saved = @js.json_parse(option("SAVED"))
    assert_not_eq(json(saved["boot"]), json(before["boot_session"]))
    assert_eq(json(before["deadline"]), 0)
    assert_eq(json(before["settings"]), json(saved["settings"]))
    assert_eq(json(before["dhcp"]["pool"]["bound"]), 4)
    let leases : FixedArray[@js.Any] = before["leases"].cast()
    assert_true(
      leases
      .iter()
      .any(row => {
        row["mac"].to_string() == mac &&
        row["name"].to_string() == "Fixed" &&
        row["address"].to_string() == fixed
      }),
    )
    for value in ["Fixed", mac, fixed] {
      page.locator("#leases", has_text=value).wait_for()
    }
    editor.click()
    ignore(lab.readers.last().unwrap().1.next(history=true))
    assert_eq(device.input_value(), mac)
    assert_eq(address.input_value(), fixed)
    return
  }
  let ip = option("ADDRESS")
  assert_eq(json(before["leases"]["length"]), 1)
  assert_eq(before["leases"]["0"]["address"].to_string(), ip)
  let settings = @js.json_parse(@js.json_stringify(before["settings"]))
  fn entries(addr : String) -> @js.Any {
    let rows : FixedArray[@js.Any] = [
      @js.from_entries([("mac", @js.any(mac)), ("address", @js.any(addr))]),
    ]
    @js.any(rows)
  }
  settings["reservations"] = entries(ip)
  assert_true(
    request(page, "config", settings) is [422, "reservation_conflict", ..],
  )
  let unchanged = lab.reload(page)
  assert_eq(json(unchanged["deadline"]), 0)
  assert_eq(json(unchanged["settings"]), json(before["settings"]))
  editor.click()
  ignore(lab.readers.last().unwrap().1.next(history=true))
  page.locator("#reservations > button").click()
  device.fill(mac)
  address.fill(fixed)
  page.locator("#language").click()
  assert_eq(page.locator("html").get_attribute("lang"), Some("en"))
  assert_eq(device.input_value(), mac)
  assert_eq(address.input_value(), fixed)
  page.locator("#apply:enabled").click()
  page.locator("#confirm:enabled").wait_for()
  page.locator("#language").click()
  assert_eq(page.locator("html").get_attribute("lang"), Some("zh-CN"))
  page.locator("#confirm:enabled").click()
  page.locator("#apply:enabled").wait_for()
  let saved = lab.reload(page)
  assert_eq(json(saved["deadline"]), 0)
  assert_eq(json(saved["settings"]["reservations"]), json(entries(fixed)))
  act(
    "save " +
    @js.json_stringify(
      @js.from_entries([
        ("boot", saved["boot_session"]),
        ("settings", saved["settings"]),
      ]),
    ),
  )
}
