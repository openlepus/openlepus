///|
async fn submit(
  page : @pw.Page,
  path : String,
  body : @js.Any,
  stale~ : Bool = false,
) -> Unit {
  match request(page, path, body) {
    [409, "trial_expired", ..] if stale => ()
    [202, ..] if !stale => ()
    _ => fail("unexpected " + path + " response")
  }
}

///|
fn ticket(net : @js.Any) -> @js.Any raise {
  assert_true(number(net["deadline"]) > 0L)
  let id = net["trial_id"].to_string()
  assert_eq(id.length(), 36)
  for ch in id {
    assert_true("0123456789abcdef-".contains(ch.to_string()))
  }
  @js.from_entries([
    ("deadline", net["deadline"]),
    ("trial_id", net["trial_id"]),
  ])
}

///|
async fn interrupted(lab : Lab) -> Unit {
  let mut page = lab.connect()
  let saved = changed(lab.reload(page)["settings"], { "last": "10.42.0.160" })
  let next = changed(saved, { "last": "10.42.0.170" })
  let router = "router"
  async fn start(settings : @js.Any) -> Unit {
    submit(page, "config", settings)
    expect(router, "^settings pending$")
    page.locator("#confirm:enabled").wait_for()
  }
  async fn pending(settings : @js.Any) -> @js.Any {
    start(settings)
    let net = lab.reload(page)
    assert_eq(json(net["settings"]), json(settings))
    ticket(net)
  }
  async fn save() -> Unit {
    let result = post(page, page.locator("#confirm:enabled"), "/confirm")
    assert_eq(result.headers().get("x-openlepus-code"), Some("saving"))
    expect(router, "^settings committed$")
    page.locator("#apply:enabled").wait_for(state=Attached)
  }
  async fn check() -> @js.Any {
    let net = lab.reload(page)
    assert_eq(json(net["controller"]), "Current")
    assert_eq(json(net["deadline"]), 0)
    assert_true(
      @js.is_undefined(net["trial_id"]) &&
      @js.is_undefined(net["wired_request"]),
    )
    assert_eq(json(net["settings"]), json(saved))
    command("owner-status")
    net
  }
  async fn reject(old : @js.Any, current : @js.Any) -> Unit {
    assert_true(json(old["trial_id"]) != json(current["trial_id"]))
    for
      body in [
        old,
        changed(old, { "deadline": json(current["deadline"]) }),
        current["deadline"],
      ] {
      submit(page, "confirm", body, stale=true)
    }
    assert_eq(json(ticket(lab.reload(page))), json(current))
  }
  async fn hold(action : String) -> Unit {
    send(router, action)
    expect(router, "^init: " + action + "$")
  }
  async fn interrupt(clear : Bool) -> Unit {
    send(router, "kill-owner")
    let pid = @string.parse_int(
      read(router, "^init: kill-owner pid=").split("=").to_array()[1],
    )
    expect(router, "^init: reaped pid=" + pid.to_string() + " status=137$")
    assert_true(
      @string.parse_int(
        read(router, "^init: owner pid=").split("=").to_array()[1],
      ) !=
      pid,
    )
    if clear {
      hold("store-clear")
    }
    expect(router, "^routing ready ")
    live(translated)
    expect(router, "^station DHCP ready$")
    if page.is_closed() {
      ignore(control("first"))
      page = lab.admin(radio=true)
    }
    {
      errdefer lab.readers.last().unwrap().1.report("owner recovery", false)
      page.locator("#apply:enabled").wait_for(state=Attached)
    }
    ignore(check())
  }
  let previous = pending(saved)
  save()
  let confirmed = check()
  if profile() != "combined" {
    let address = client_lease(confirmed)
    let original = workers("dhcp-status")
    start(next)
    async fn sample() -> (@js.Any, Array[String], Array[String]) {
      let mut state = @js.undefined()
      let mut dhcp = []
      let mut dns = []
      @async.with_task_group(group => {
        group.spawn_bg(() => state = lab.reload(page))
        dhcp = workers("dhcp-status")
        dns = workers("dns-status")
      })
      assert_eq(json(state["settings"]), json(next))
      (state, dhcp, dns)
    }
    let (active, dhcp, dns) = sample()
    let trial = ticket(active)
    assert_true(dhcp[0] != original[0] && dhcp[1] == original[1])
    if profile() == "native" {
      carrier(false)
    }
    @async.with_task_group(group => {
      group.spawn_bg(() => page.locator("#status[data-state=stale]").wait_for())
      send(router, "restart")
    })
    expect(router, "^init: started pid=")
    page.locator("#confirm:enabled").wait_for()
    let (resumed, d2, n2) = sample()
    assert_eq(json(ticket(resumed)), json(trial))
    assert_eq(client_lease(resumed), address)
    assert_eq(d2, dhcp)
    assert_eq(n2, dns)
    if profile() == "native" {
      assert_true(json(previous["trial_id"]) != json(trial["trial_id"]))
      submit(page, "confirm", previous, stale=true)
      assert_true(page.locator("#confirm").is_enabled())
      carrier(true)
    }
    live(translated)
    expect(router, "^settings restored$", timeout=65000)
    page.locator("#apply:enabled").wait_for(state=Attached)
    assert_eq(client_lease(check()), address)
    let restored = workers("dhcp-status")
    assert_true(restored[0] != dhcp[0] && restored[1] == dhcp[1])
    live(translated)
  }
  hold("hold-activation")
  submit(page, "config", next)
  expect(router, "^owner: activation held$")
  page.close()
  interrupt(false)
  let queued = pending(next)
  send(router, "pause-owner")
  expect(router, "^init: pause-owner pid=")
  submit(page, "confirm", queued)
  interrupt(false)
  let replacing = pending(next)
  reject(queued, replacing)
  hold("store-sync")
  submit(page, "confirm", replacing)
  page.locator("#storage[data-wired=sync_pending]").wait_for()
  interrupt(true)
  hold("hold-rollback")
  ignore(pending(next))
  expect(router, "^owner: rollback held$", timeout=65000)
  interrupt(false)
  hold("hold-radio")
  for _ in 0..<2 {
    expect(router, "^wireless unavailable$")
  }
  live(translated)
  let degraded = lab.reload(page)
  assert_eq(json(degraded["controller"]), "Current")
  assert_eq(json(degraded["evidence"]["radio"]["state"]), "Unknown")
  assert_true(page.locator("#apply").is_enabled())
  hold("clear-radio")
  expect(router, "^station DHCP ready$")
  ignore(check())
  let prior = pending(next)
  send(router, "reboot")
  expect(router, "init: ready pid=1", timeout=240000)
  expect(router, "routing ready")
  live(translated)
  expect(router, "^station DHCP ready$")
  page.locator("#apply:enabled").wait_for(state=Attached, timeout=60000)
  ignore(check())
  let current = pending(next)
  reject(prior, current)
  save()
  assert_eq(json(lab.reload(page)["settings"]), json(next))
}
