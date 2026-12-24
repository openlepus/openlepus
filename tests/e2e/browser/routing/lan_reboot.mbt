///|
async fn wired_trial(page : @pw.Page, settings : @js.Any) -> Unit {
  submit(page, "config", settings)
  act("pending")
  page.locator("#confirm:enabled").wait_for()
}

///|
async fn wired_commit(page : @pw.Page) -> Unit {
  let result = post(page, page.locator("#confirm:enabled"), "/confirm")
  assert_eq(result.headers().get("x-openlepus-code"), Some("saving"))
  act("committed")
  page.locator("#apply:enabled").wait_for(state=Attached)
}

///|
async fn lan_reboot(lab : Lab) -> Unit {
  let page = lab.admin()
  let initial = lab.reload(page)
  let leased = client_lease(initial)
  let saved = changed(initial["settings"], {
    "last": "10.42.0.151",
    "reservations": [{ "mac": "52:54:00:00:13:01", "address": "10.42.0.151" }],
  })
  wired_trial(page, saved)
  wired_commit(page)
  let offline = control("bind")
  assert_not_eq(offline, leased)
  wired_trial(page, initial["settings"])
  let pending = lab.reload(page)
  assert_eq(json(pending["settings"]), json(initial["settings"]))
  assert_true(
    number(pending["deadline"]) > 0L && !@js.is_undefined(pending["trial_id"]),
  )
  act("reboot")
  page.locator("#status[data-state=stale]").wait_for()
  act("ready")
  page.locator("#status[data-state=fresh]").wait_for(timeout=60000)
  let restored = lab.reload(page)
  assert_eq(json(restored["settings"]), json(saved))
  assert_eq(number(restored["deadline"]), 0L)
  assert_true(
    @js.is_undefined(restored["trial_id"]) &&
    @js.is_undefined(restored["wired_request"]),
  )
  assert_eq(json(restored["controller"]), "Current")
  assert_eq(json(restored["storage"]["wired"]), "ready")
  assert_eq(json(restored["dhcp"]["storage"]), "Ready")
  assert_eq(json(restored["dhcp"]["pool"]["bound"]), 2)
  let leases : FixedArray[@js.Any] = restored["leases"].cast()
  assert_true(
    leases
    .iter()
    .any(row => {
      row["name"].to_string() == "openlepus-client" &&
      row["address"].to_string() == leased
    }),
  )
  assert_true(
    leases
    .iter()
    .any(row => {
      row["mac"].to_string() == "52:54:00:00:13:02" &&
      row["address"].to_string() == offline
    }),
  )
  act("verify")
}

///|
async fn dns_pool(lab : Lab) -> Unit {
  let page = lab.admin()
  let settings = lab.reload(page)["settings"]
  act("reader")
  wired_trial(page, changed(settings, { "last": "10.42.0.155" }))
  wired_commit(page)
  act("bind")
  wired_trial(page, settings)
  act("removed")
  act("restored")
  wired_trial(page, settings)
  wired_commit(page)
  act("removed")
}
