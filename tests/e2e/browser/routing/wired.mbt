///|
fn json(value : @js.Any) -> Json raise {
  @json.parse(@js.json_stringify(value))
}

///|
fn fresh(evidence : @js.Any) -> Unit raise {
  let age = @string.parse_int64(evidence["sampled_at"].to_string()) -
    @string.parse_int64(evidence["radio"]["at"].to_string())
  assert_true(age >= 0L && age < 6L)
}

///|
async fn inventory(lab : Lab, absent : Bool) -> Unit {
  let page = lab.admin(check=false)
  let en = lab.second(page)
  let network = lab.reload(en)
  let radio = network["evidence"]["radio"]
  assert_eq(json(network["controller"]), "Current")
  assert_true(@js.is_undefined(network["wireless"]))
  assert_eq(json(radio["source"]), "Inventory")
  assert_eq(json(radio["state"]), if absent { "Absent" } else { "Unknown" })
  assert_eq(json(radio["stations_known"]), false)
  fresh(network["evidence"])
  assert_eq(json(network["leases"]["length"]), 1)
  let state = if absent { "absent" } else { "unknown" }
  for (view, label) in [(page, "硬件清单"), (en, "Radio inventory")] {
    view.locator("#wifi-state[data-state=" + state + "]").wait_for()
    assert_true(view.locator("#wifi-when").inner_text().contains(label))
    assert_eq(view.locator("#wifi-toggle").is_hidden(), absent)
    assert_true(view.locator("#wifi-apply").is_disabled())
    assert_true(view.locator("#apply").is_enabled())
    assert_eq(view.locator("#lease-count").text_content(), Some("1"))
  }
}

///|
async fn wired(lab : Lab, read_only : Bool) -> Unit {
  let router = "router"
  let page = lab.admin()
  let en = lab.second(page)
  if !read_only {
    return offline(lab, router, page, en)
  }
  let before = lab.reload(en)
  assert_eq(json(before["settings"]["last"]), "10.42.0.141")
  page.locator("#wired-toggle").click()
  page.locator("#set-last").fill("10.42.0.160")
  page.locator("#apply").click()
  expect(router, "^settings pending$")
  page.locator("#confirm:enabled").click()
  for view in [page, en] {
    view.locator("#storage[data-wired=write_failed]").wait_for()
  }
  let pending = lab.reload(en)
  assert_eq(json(pending["settings"]["last"]), "10.42.0.160")
  assert_true(@string.parse_int64(pending["deadline"].to_string()) > 0L)
  expect(router, "^settings restored$")
  let restored = lab.reload(en)
  assert_eq(json(restored["settings"]), json(before["settings"]))
  assert_eq(json(restored["deadline"]), 0)
  assert_eq(json(restored["controller"]), "Current")
}

///|
async fn confirm(page : @pw.Page, router : String) -> Unit {
  page.locator("#apply:enabled").click()
  expect(router, "^settings pending$")
  page.locator("#confirm:enabled").click()
  expect(router, "^settings committed$")
}

///|
async fn offline(
  lab : Lab,
  router : String,
  page : @pw.Page,
  en : @pw.Page,
) -> Unit {
  for view in [page, en] {
    view.locator("#setup[data-state=ready]").wait_for()
    view.locator("#wifi-state[data-state=absent]").wait_for()
    assert_true(view.locator("#wifi-toggle").is_hidden())
    assert_true(view.locator("#apply").is_enabled())
  }
  let network = lab.reload(en)
  assert_eq(json(network["controller"]), "Current")
  assert_true(@js.is_undefined(network["wireless"]))
  assert_eq(json(network["evidence"]["radio"]["state"]), "Absent")
  assert_eq(json(network["evidence"]["internet"]), "Unverified")
  fresh(network["evidence"])
  send(router, "poweroff")
  page.locator("#wired-toggle").click()
  for
    (id, value) in [
      ("wan", "10.43.0.6"),
      ("wan-prefix", "29"),
      ("gateway", "10.43.0.5"),
      ("resolver", "10.43.0.4"),
      ("first", "10.42.0.117"),
    ] {
    page.locator("#set-" + id).fill(value)
  }
  confirm(page, router)
  en.locator("#apply:enabled").wait_for(state=Attached)
  let observation = lab.subscription(en)
  let saved = observation.data["network.status"]
  assert_true(@js.is_undefined(saved["setup_lan"]))
  assert_true(en.locator("#setup").is_hidden())
  let settings = network["settings"]
  settings["first"] = @js.any("10.42.0.117")
  settings["wan"] = @js.any("10.43.0.6")
  settings["wan_prefix"] = @js.any(29)
  settings["gateway"] = @js.any("10.43.0.5")
  settings["resolver"] = @js.any("10.43.0.4")
  assert_eq(json(saved["settings"]), json(settings))
  assert_eq(json(saved["wan"]["address"]), "10.43.0.6/29")
  assert_eq(json(saved["lan"]["address"]), "10.42.0.1/24")
  assert_eq(json(saved["deadline"]), 0)
  assert_eq(json(saved["evidence"]["radio"]["state"]), "Absent")
  let start = @string.parse_int64(saved["evidence"]["radio"]["at"].to_string())
  ignore(
    observe(observation.feed, 10000, frame => {
      let net = frame_network(frame)
      !@js.is_undefined(net) &&
      net["evidence"]["radio"]["state"].to_string() == "Absent" &&
      number(net["evidence"]["radio"]["at"]) > start
    }),
  )
  if !page.locator("#set-dhcp").is_visible() {
    page.locator("#wired-toggle").click()
  }
  page.locator("#set-dhcp").check()
  confirm(page, router)
  let waiting = lab.reload(en)
  settings["wan_mode"] = @js.any("Dhcp")
  assert_eq(json(waiting["settings"]), json(settings))
  assert_eq(json(waiting["uplink"]), { "state": "Waiting" })
  ignore(control("upstream"))
  let upstream = "upstream"
  en.locator("#wan-ip", has_text="192.0.2.40/24").wait_for()
  page.locator("#wan-resolver", has_text="203.0.113.53").wait_for()
  send(upstream, "uplink-next")
  expect(upstream, "^uplink ready 198.51.100.1$")
  let nak = read(upstream, "DHCPNAK(eth0) 192.0.2.40 ", timeout=150000)
  assert_true(nak.has_suffix("wrong network"))
  en.locator("#wan-ip", has_text="198.51.100.60/25").wait_for(timeout=45000)
  page.locator("#wan-resolver", has_text="203.0.113.54").wait_for()
  let rebound = lab.reload(en)
  assert_eq(json(rebound["uplink"]["gateway"]), "198.51.100.1")
  assert_eq(json(rebound["settings"]), json(waiting["settings"]))
}
