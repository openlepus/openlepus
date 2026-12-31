///|
/// The worker acknowledges socket ownership before restoring its lease table.
async fn device_lease(lab : Lab, page : @pw.Page) -> @js.Any {
  let stream = lab.subscription(page)
  let initial = stream.data["network.status"]
  let state = if json(initial["dhcp"]["storage"]) == "Loading" {
    frame_network(
      observe(stream.feed, 15000, frame => {
        let net = frame_network(frame)
        !@js.is_undefined(net) && json(net["dhcp"]["storage"]) != "Loading"
      }),
    )
  } else {
    initial
  }
  assert_eq(json(state["dhcp"]["storage"]), "Ready")
  assert_eq(number(state["leases"]["length"]), 1L)
  assert_eq(state["leases"]["0"]["address"].to_string(), option("ADDRESS"))
  state
}

///|
async fn restart_trials(lab : Lab, page : @pw.Page) -> Unit {
  async fn reject(body : @js.Any) -> Unit {
    assert_true(request(page, "service/restart", body) is [409, ..])
  }
  async fn restart(
    view : @pw.Page,
    role : String,
    message : String,
  ) -> @js.Any {
    if !view.locator("#service-restart-refresh").is_visible() {
      view.locator("#diagnostics summary").first().click()
    }
    view.locator("#service-restart-refresh").click()
    view.locator("#service-restart-" + role + ":enabled").click()
    view.locator("#service-restart-confirm:enabled").click()
    view.locator("#service-restart-feedback", has_text=message).wait_for()
    review(view, "restart")
  }
  let before = review(page, "restart")
  let stale = intent(before, "lan-dnsd")
  stale["owner"] = @js.any("stale-owner")
  reject(stale)
  assert_eq(json(review(page, "restart")), json(before))
  let dns = restart(page, "dns", "服务已重启")
  assert_eq(json(dns["owner"]), json(before["owner"]))
  assert_not_eq(json(dns["lan-dnsd"]), json(before["lan-dnsd"]))
  assert_eq(json(dns["lan-dhcpd"]), json(before["lan-dhcpd"]))
  reject(intent(before, "lan-dnsd"))
  assert_eq(json(review(page, "restart")), json(dns))
  let en = lab.admin(english=true, check=false)
  let dhcp = restart(en, "dhcp", "Service restarted.")
  assert_eq(json(dhcp["lan-dnsd"]), json(dns["lan-dnsd"]))
  assert_not_eq(json(dhcp["lan-dhcpd"]), json(dns["lan-dhcpd"]))
  ignore(device_lease(lab, en))
  @runner.check_width(en)
  page.locator("#wired-toggle").click()
  for confirm in [true, false] {
    page.locator("#apply:enabled").wait_for()
    let prior = if confirm { dhcp } else { review(page, "restart") }
    assert_true(number(prior["lan-dnsd"]) > 0L)
    page
    .locator("#set-last")
    .fill(if confirm { "10.42.0.160" } else { "10.42.0.170" })
    page.locator("#apply").click()
    act("pending")
    page.locator("#confirm:enabled").wait_for()
    let trial = lab.reload(en)
    assert_true(number(trial["deadline"]) > 0L)
    let during = review(page, "restart")
    for key in ["lan-dnsd", "lan-dhcpd"] {
      assert_eq(json(during[key]), Json::null())
    }
    reject(intent(prior, "lan-dnsd"))
    let after = lab.reload(en)
    for key in ["deadline", "trial_id"] {
      assert_eq(json(after[key]), json(trial[key]))
    }
    if confirm {
      page.locator("#confirm:enabled").click()
      act("commit")
    } else {
      // The other page can still be showing the trial when this one
      // observes rollback. Editing before its form settles loses the edit.
      page.locator("#confirm:enabled").wait_for()
      assert_eq(page.locator("#set-last").input_value(), "10.42.0.170")
      act("restore")
      page.locator("#apply:enabled").wait_for()
      assert_eq(page.locator("#set-last").input_value(), "10.42.0.160")
    }
    let done = device_lease(lab, en)
    assert_eq(number(done["deadline"]), 0L)
    assert_eq(json(done["settings"]["last"]), "10.42.0.160")
  }
  en.close()
}

///|
async fn embedded(lab : Lab) -> Unit {
  let page = lab.admin()
  let net = device_lease(lab, page)
  assert_eq(json(net["controller"]), "Current")
  assert_eq(json(net["leases"]["0"]["name"]), "Desk")
  let api = @pw.driver()
    .request()
    .new_context(base_url=lab.origin, ignore_https_errors=true)
  defer @async.protect_from_cancel(() => api.dispose())
  for
    key in [
      "service/restart", "network/links", "network/addresses", "network/routes",
      "network/neighbors",
    ] {
    assert_eq(api.get("/api/v1/" + key).status(), 200)
  }
  restart_trials(lab, page)
  act("upstream")
  if !page.locator("#set-dhcp").is_visible() {
    page.locator("#wired-toggle").click()
  }
  page.locator("#set-dhcp").check()
  let applied = post(page, page.locator("#apply:enabled"), "/config")
  guard applied.request().post_data() is Some(body) &&
    @json.parse(body) is { "wan_mode": "Dhcp", "last": "10.42.0.160", .. } else {
    fail("expected DHCP on the restored LAN pool")
  }
  act("pending")
  page.locator("#confirm:enabled").click()
  act("commit")
  let waiting = device_lease(lab, page)
  assert_eq(json(waiting["controller"]), "Current")
  assert_eq(json(waiting["settings"]["wan_mode"]), "Dhcp")
  assert_eq(json(waiting["uplink"]["state"]), "Waiting")
  act("waiting")
  page.locator("#wan-ip", has_text="192.0.2.40/24").wait_for(timeout=80000)
  page.locator("#wan-link[data-state=up]").wait_for()
  act("bound")
  let bound = device_lease(lab, page)
  assert_eq(json(bound["uplink"]["state"]), "Bound")
  device_reports(api, lab, page, bound)
}

///|
fn strict_keys(row : @js.Any, keys : Array[String]) -> Unit raise {
  let actual = @js.object_keys(row)
  actual.sort()
  keys.sort()
  assert_eq(actual, keys)
}

///|
async fn device_reports(
  api : @pw.APIRequestContext,
  lab : Lab,
  page : @pw.Page,
  bound : @js.Any,
) -> Unit {
  async fn body(response : @pw.APIResponse) -> @js.Any {
    assert_eq(response.status(), 200)
    assert_eq(response.headers()["cache-control"], "no-store")
    @js.json_parse(response.text())
  }
  async fn get(path : String) -> @js.Any {
    body(api.get("/api/v1/" + path))
  }
  let proc = "diagnostics/proc/"
  for
    path in [
      proc + "cmdline",
      proc + "kmsg",
      proc + "kernel-summary?raw=1",
      "filesystems?path=/tmp",
      "filesystems/tmp",
    ] {
    assert_eq(api.get("/api/v1/" + path).status(), 404)
  }
  let kernel = get(proc + "kernel-summary")
  assert_eq(json(kernel["0"]), "Snapshot")
  let counts = kernel["1"]
  strict_keys(counts, [
    "io_errors", "levels", "link_down", "link_up", "oom", "unknown",
  ])
  let levels : FixedArray[@js.Any] = counts["levels"].cast()
  assert_eq(levels.length(), 8)
  let mut positive = false
  for key in @js.object_keys(counts) {
    let values = if key == "levels" { levels } else { [counts[key]] }
    for val in values {
      let n = number(val)
      assert_true(n >= 0L && n <= 262144L)
      if key == "levels" && n > 0L {
        positive = true
      }
    }
  }
  assert_true(positive)
  for
    key in [
      "directory", "uptime", "statistics", "memory", "filesystems", "interfaces",
      "routes",
    ] {
    let report = get(proc + key)
    assert_eq(json(report["0"]), "Content")
    let text = report["1"].to_string()
    assert_true(text != "" && @utf8.encode(text).length() <= 65536)
    assert_false(text.contains(option("FINGERPRINT")))
    match key {
      "memory" => assert_true(text.contains("MemTotal:"))
      "interfaces" => assert_true(text.contains("eth0:"))
      "routes" => assert_true(text.has_prefix("Iface"))
      "directory" => assert_true(text.split("\n").count() <= 256)
      _ => ()
    }
  }
  let panel = page.locator("#diagnostics summary").first()
  if !page.locator("#proc-read").is_visible() {
    panel.click()
  }
  ignore(page.locator("#proc-source").select_option("memory"))
  page.locator("#proc-read").click()
  page.locator("#proc-output", has_text="MemTotal:").wait_for()
  page.locator("#proc-tail").check()
  assert_eq(
    page.locator("#proc-output").text_content().unwrap().split("\n").count(),
    20,
  )
  panel.click()
  for
    (kind, query) in [
      ("EchoReply", "[\"Echo\",\"192.0.2.2\"]"),
      ("DnsAnswer", "[\"Resolve\",{\"name\":\"desk.lan.test\",\"ipv6\":false}]"),
    ] {
    let probe = body(
      api.post("/api/v1/diagnostics/probe", data=query, headers={
        "origin": lab.origin,
        "content-type": "application/json",
      }),
    )
    let result = probe["outcome"]
    assert_eq(result["0"].to_string(), kind)
    if kind == "EchoReply" {
      assert_true(number(result["1"]) >= 0L)
    } else {
      assert_eq(number(result["1"]["rcode"]), 0L)
      let records : FixedArray[@js.Any] = result["1"]["records"].cast()
      assert_true(
        records
        .iter()
        .any(row => {
          row["owner"].to_string() == "desk.lan.test" &&
          row["kind"]["0"].to_string() == "A" &&
          row["value"].to_string() == option("ADDRESS")
        }),
      )
    }
  }
  let listeners = get("listeners")
  assert_true(json(listeners["ipv6_available"]) is (True | False))
  let sockets : FixedArray[@js.Any] = listeners["sockets"].cast()
  for (protocol, port) in [("tcp", "443"), ("udp", "53")] {
    assert_true(
      sockets
      .iter()
      .any(row => {
        row["protocol"].to_string() == protocol &&
        row["port"].to_string() == port
      }),
    )
  }
  async fn table(name : String, kind : String) -> Array[@js.Any] {
    let rows : FixedArray[@js.Any] = get("network/" + name)["rows"].cast()
    rows
    .iter()
    .filter(row => row["0"].to_string() == kind)
    .map(row => row["1"])
    .to_array()
  }
  let wan = table("links", "Link").filter(row => {
    row["name"].to_string() == "eth1"
  })
  assert_eq(wan.length(), 1)
  let index = wan[0]["index"].to_string()
  assert_true(number(wan[0]["index"]) > 0L)
  assert_true(
    table("addresses", "Address").any(row => {
      row["index"].to_string() == index &&
      row["address"].to_string() + "/" + row["prefix"].to_string() ==
      bound["wan"]["address"].to_string()
    }),
  )
  assert_true(
    table("routes", "Route").any(row => {
      row["output"].to_string() == index &&
      row["prefix"].to_string() == "0" &&
      row["gateway"].to_string() == "192.0.2.2"
    }),
  )
  assert_true(
    table("neighbors", "Neighbor").any(row => {
      row["index"].to_string() == index &&
      row["address"].to_string() == "192.0.2.2" &&
      row["mac"].to_string() == "52:54:00:22:11:01"
    }),
  )
  let volumes = get("filesystems")
  strict_keys(volumes, ["root", "state"])
  assert_true(json(volumes["root"]) is Object(_))
  let state = volumes["state"]
  assert_true(
    number(state["total_bytes"]) > 0L &&
    number(state["free_bytes"]) >= number(state["available_bytes"]),
  )
  let processes : FixedArray[@js.Any] = get("processes")["processes"].cast()
  let roles : Map[String, @js.Any] = Map([])
  for row in processes {
    strict_keys(row, ["name", "parent", "pid", "role", "rss_kib", "state"])
    for key in ["parent", "pid"] {
      assert_true(number(row[key]) >= 0L)
    }
    let name = row["name"].to_string()
    assert_false(name == "lsh" || name.contains(option("FINGERPRINT")))
    roles[row["role"].to_string()] = row
  }
  for key in ["manager", "network"] {
    assert_eq(json(roles[key]["parent"]), "1")
  }
  for key in ["httpd", "dhcpd", "dnsd"] {
    assert_eq(json(roles[key]["parent"]), json(roles["network"]["pid"]))
  }
  panel.click()
  page.locator("#process-refresh").click()
  page.get_by_text("进程快照，点击可刷新").wait_for()
  assert_true(page.locator("#process-rows").inner_text().contains("manager"))
  let en = lab.admin(english=true, check=false)
  en.locator("#diagnostics summary").first().click()
  en.locator("#table-routes").click()
  en.locator("#table-rows td", has_text="192.0.2.2").first().wait_for()
  en.locator("#process-refresh").click()
  en.get_by_text("Process snapshot. Select again to refresh").wait_for()
  assert_true(en.locator("#process-rows").inner_text().contains("dnsd"))
  @runner.check_width(en)
  en.close()
}
