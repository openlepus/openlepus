///|
async fn review(page : @pw.Page, name : String) -> @js.Any {
  let data = page.call_probe("serviceReview", args=[Json::string(name)])
  @js.json_parse(data.stringify())
}

///|
fn intent(snapshot : @js.Any, target : String) -> @js.Any {
  @js.from_entries([
    ("owner", snapshot["owner"]),
    ("target", @js.any(target)),
    ("epoch", snapshot[target]),
  ])
}

///|
async fn restart_services(lab : Lab) -> Unit {
  let page = lab.admin()
  async fn restart(name : String) -> Unit {
    page.locator("#service-restart-refresh").click()
    page.locator("#service-restart-" + name + ":enabled").click()
    page.locator("#service-restart-confirm:enabled").click()
    page
    .locator("#service-restart-feedback", has_text="服务已重启")
    .wait_for(timeout=20000)
  }
  async fn open_panel() -> Unit {
    if !page.locator("#service-restart-refresh").is_visible() {
      page.locator("#diagnostics summary").first().click()
    }
  }
  fn lease(net : @js.Any) -> Unit raise {
    let leases : FixedArray[@js.Any] = net["leases"].cast()
    assert_true(
      leases
      .iter()
      .any(row => {
        row["mac"].to_string() == "52:54:00:00:13:0b" &&
        row["address"].to_string() == option("PHONE")
      }),
    )
    assert_true(
      leases
      .iter()
      .any(row => {
        row["mac"].to_string() == "52:54:00:00:13:0a" &&
        row["address"].to_string() == option("ADDRESS")
      }),
    )
  }
  async fn reject(name : String, body : @js.Any) -> Unit {
    assert_true(request(page, "service/" + name, body) is [409, ..])
  }
  let prior = review(page, "restart")
  act("lock")
  reject("restart", intent(prior, "lan-dnsd"))
  act("busy")
  assert_eq(json(review(page, "restart")), json(prior))
  act("release")
  open_panel()
  for key in ["dns", "dhcp"] {
    let snapshot = review(page, "restart")
    restart(key)
    act(key)
    reject("restart", intent(snapshot, "lan-" + key + "d"))
  }
  act("cli-dns")
  let before = review(page, "restart")
  act("denied")
  assert_eq(json(review(page, "restart")), json(before))
  let old = review(page, "manager")
  restart("manager")
  page.locator("#status[data-state=fresh]").wait_for()
  act("manager")
  let current = review(page, "manager")
  assert_eq(json(current["owner"]), json(old["owner"]))
  assert_not_eq(json(current["epoch"]), json(old["epoch"]))
  reject("manager", old)
  act("cli-manager")
  let recovered = lab.reload(page)
  assert_eq(json(recovered["controller"]), "Current")
  lease(recovered)
  assert_eq(json(review(page, "restart")), json(before))
  open_panel()
  for i, key in ["web-ntp", "web-https", "cli-ntp", "cli-https"] {
    let https = key.has_suffix("https")
    let target = if https { "httpd" } else { "ntpd" }
    let snapshot = review(page, "restart")
    assert_false(@js.is_undefined(snapshot[target]))
    if key.has_prefix("web") {
      restart(if https { "https" } else { "ntp" })
    }
    act(key)
    page.locator("#status[data-state=fresh]").wait_for()
    let stale = intent(snapshot, target)
    if https {
      stale["operation"] = @js.any("stale-" + (i + 1).to_string())
    }
    reject("restart", stale)
  }
  if !page.locator("#set-last").is_visible() {
    page.locator("#wired-toggle").click()
    ignore(lab.readers.last().unwrap().1.next(history=true))
  }
  page.locator("#set-last").fill("10.42.0.160")
  page.locator("#apply:enabled").click()
  act("pending")
  page.locator("#confirm:enabled").wait_for()
  let trial = lab.reload(page)
  assert_true(
    number(trial["deadline"]) > 0L && !@js.is_undefined(trial["trial_id"]),
  )
  let blocked = review(page, "network")
  assert_eq(json(blocked["target"]), "network")
  reject("network", blocked)
  act("trial")
  let retained = lab.reload(page)
  for field in ["trial_id", "deadline"] {
    assert_eq(json(retained[field]), json(trial[field]))
  }
  act("restored")
  let restored = lab.reload(page)
  assert_eq(json(restored["deadline"]), 0)
  assert_eq(
    json(restored["settings"]["last"]),
    json(recovered["settings"]["last"]),
  )
  lease(restored)
  for key in ["web-network", "cli-network"] {
    let previous = review(page, "network")
    if key == "web-network" {
      open_panel()
      restart("network")
    }
    act(key)
    page.locator("#status[data-state=fresh]").wait_for()
    let net = lab.reload(page)
    assert_eq(json(net["controller"]), "Current")
    assert_eq(json(net["deadline"]), 0)
    assert_eq(json(net["settings"]), json(restored["settings"]))
    lease(net)
    assert_not_eq(
      json(review(page, "network")["epoch"]),
      json(previous["epoch"]),
    )
    reject("network", previous)
  }
}
