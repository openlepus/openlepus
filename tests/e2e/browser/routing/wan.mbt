///|
fn profile() -> String {
  @env.get_env_var("OPENLEPUS_SERVICES").unwrap_or("combined")
}

///|
fn dual() -> Bool {
  profile() is ("native" | "dns")
}

///|
async fn workers(name : String) -> Array[String] {
  control("router\ncommand\n" + name)
  .split(" ")
  .map(x => x.to_owned())
  .to_array()
}

///|
async fn command(name : String) -> Unit {
  ignore(control("router\ncommand\n" + name))
}

///|
async fn carrier(up : Bool) -> Unit {
  ignore(control("carrier\n" + up.to_string()))
}

///|
fn client_lease(net : @js.Any) -> String raise {
  assert_eq(json(net["leases"]["length"]), 1)
  let lease = net["leases"]["0"]
  assert_eq(json(lease["mac"]), "52:54:00:00:02:02")
  assert_eq(json(lease["name"]), "openlepus-client")
  assert_true(
    number(lease["expires"]) > number(net["evidence"]["wired_dhcp_epoch"]),
  )
  lease["address"].to_string()
}

///|
async fn renew(check~ : Bool = false) -> String {
  control("client\nrenew\n" + check.to_string())
}

///|
async fn linux_wan(
  ip~ : String = "",
  gateway~ : String = "192.0.2.1",
  resolver~ : String = "",
  default_route~ : Bool = true,
) -> Unit {
  let rows = []
  if ip != "" {
    rows.push("inet " + ip)
    if default_route {
      rows.push("default via " + gateway)
    }
  }
  if resolver != "" {
    rows.push("server=" + resolver)
    if dual() {
      rows.push(
        if resolver.has_suffix(".53") {
          "server=203.0.113.55"
        } else {
          "server=203.0.113.56"
        },
      )
    }
  }
  assert_eq(control("router\ncommand\nwan-status"), rows.join("\n"))
}

///|
async fn check_dns(
  stream : Subscription,
  page : @pw.Page,
  en : @pw.Page,
  online : Bool,
  previous~ : Int64 = 0L,
) -> Int64 {
  if !dual() {
    return 0L
  }
  fn matches(net : @js.Any) -> Bool raise {
    if @js.is_undefined(net) || @js.is_undefined(net["dns"]) {
      return false
    }
    let sample = net["dns"]["wired"]
    !@js.is_undefined(sample) &&
    sample["readiness"].to_string() == "Ready" &&
    sample["has_resolver"].to_string() == online.to_string() &&
    (if online {
      number(sample["alternate_successes"]) > previous
    } else {
      @js.is_undefined(sample["upstream"]) &&
      @js.is_undefined(sample["upstream_at"])
    })
  }
  let initial = stream.data["network.status"]
  let net = if matches(initial) {
    initial
  } else {
    frame_network(observe(stream.feed, 30000, f => matches(frame_network(f))))
  }
  let sample = net["dns"]["wired"]
  let n = number(sample["alternate_successes"])
  assert_true(
    number(sample["alternate_attempts"]) >= n &&
    number(sample["forwarded"]) >= n,
  )
  assert_false(@js.json_stringify(sample).contains("transfer.example.com"))
  for
    (view, label, offline) in [
      (page, "本地服务就绪", "无上游服务器"),
      (en, "Local service ready", "No upstream server"),
    ] {
    view.locator("#dns-wired-local", has_text=label).wait_for()
    if online {
      view.wait_for_probe("alternateReached", args=[Json::number(n.to_double())])
    } else {
      view.locator("#dns-wired-upstream", has_text=offline).wait_for()
    }
  }
  n
}

///|
async fn wan(lab : Lab) -> Unit {
  let page = lab.admin(check=false)
  let en = lab.second(page)
  let original = lab.reload(en)["settings"]
  assert_eq(json(original["wan_mode"]), "Static")
  let leased = changed(original, { "wan_mode": "Dhcp" })
  let a = "192.0.2.40/24"
  let b = "198.51.100.60/25"
  let r = "203.0.113.53"
  let first = "^probe source=192.0.2.40 destination=203.0.113.80$"
  let second = "^probe source=198.51.100.60 destination=203.0.113.81$"
  let fixed = "^probe source=192.0.2.2 destination=203.0.113.80$"
  async fn mode(enabled : Bool) -> Unit {
    let dhcp = page.locator("#set-dhcp")
    if !dhcp.is_visible() {
      page.locator("#wired-toggle").click()
    }
    dhcp.set_checked(enabled)
    ignore(post(page, page.locator("#apply"), "/config"))
    expect("router", "^settings pending$")
    page.locator("#confirm:enabled").click()
    expect("router", "^settings committed$")
    page.locator("#apply:enabled").wait_for(state=Attached)
  }
  async fn active(ip : String, timeout : Int32, waiting : Bool) -> Unit {
    let (zh, english, gateway, resolver) = match ip {
      "—" =>
        if waiting {
          ("DHCP · 等待中", "DHCP · Waiting", "—", "—")
        } else {
          ("DHCP · 已失效", "DHCP · Expired", "—", "—")
        }
      "192.0.2.2/24" => ("静态", "Static", "192.0.2.1", "192.0.2.1")
      "198.51.100.60/25" =>
        ("DHCP · 已获取", "DHCP · Bound", "198.51.100.1", "203.0.113.54")
      _ => ("DHCP · 已获取", "DHCP · Bound", "192.0.2.1", r)
    }
    for (view, label) in [(page, zh), (en, english)] {
      view.wait_for_probe(
        "wanMatches",
        args=[Json::array([label, ip, gateway, resolver].map(Json::string))],
        timeout~,
      )
      @runner.check_width(view)
    }
    println(english + " " + ip)
  }
  fn expired(net : @js.Any) -> Unit raise {
    assert_eq(json(net["uplink"]), { "state": "Expired" })
    assert_eq(json(net["wan"]["address"]), "")
    assert_true(@js.is_undefined(net["evidence"]["gateway_ping"]))
    assert_eq(json(net["controller"]), "Current")
  }
  active("192.0.2.2/24", 30000, false)
  live(fixed)
  mode(true)
  active(a, 30000, false)
  let stream = lab.subscription(en)
  let bound = stream.data["network.status"]
  assert_eq(json(bound["settings"]), json(leased))
  assert_eq(json(bound["wan"]["address"]), Json::string(a))
  ignore(number(bound["uplink"]["expires_at"]))
  let services = workers("dns-status")
  let dhcp_before = workers("dhcp-status")
  assert_true(@string.parse_int(services[0]) > 1)
  assert_true(@string.parse_int(dhcp_before[0]) > 1)
  // An upstream change must leave the existing LAN workers in place.
  async fn same_workers() -> Unit {
    assert_eq(workers("dns-status"), services)
    assert_eq(workers("dhcp-status"), dhcp_before)
  }
  linux_wan(ip=a, resolver=r)
  live(first)
  ignore(check_dns(stream, page, en, true))
  carrier(false)
  live("^probe failed$")
  active("—", 10000, false)
  linux_wan()
  let disconnected = lab.reload(page)
  expired(disconnected)
  assert_eq(json(disconnected["settings"]), json(leased))
  assert_true(page.locator("#apply").is_enabled())
  carrier(true)
  active(a, 30000, false)
  linux_wan(ip=a, resolver=r)
  live(first)
  let restored = lab.subscription(en)
  let initial = number(restored.data["network.status"]["uplink"]["expires_at"])
  // Lose only the route. Keep the DHCP lease and the resolver channel
  // alive until a real renewal of the same address repairs forwarding.
  let generation = if profile() == "native" {
    let before = control("router\ncommand\nwan-drop-default")
    linux_wan(ip=a, resolver=r, default_route=false)
    live("^probe failed$")
    Some(before)
  } else {
    None
  }
  let renewed = frame_network(
      observe(restored.feed, 80000, f => {
        let net = frame_network(f)
        !@js.is_undefined(net) &&
        net["uplink"]["state"].to_string() == "Bound" &&
        number(net["uplink"]["expires_at"]) > initial
      }),
    )["uplink"]
  assert_eq(
    json(renewed),
    json(
      changed(bound["uplink"], { "expires_at": json(renewed["expires_at"]) }),
    ),
  )
  linux_wan(ip=a, resolver=r)
  live(first)
  same_workers()
  if generation is Some(before) {
    assert_eq(control("router\ncommand\nwan-resolver-generation"), before)
  }
  async fn upstream(action : String, reply : String) -> Unit {
    send("upstream", "uplink-" + action)
    expect("upstream", "^uplink " + reply + "$")
  }
  upstream("off", "offline")
  live("^probe failed$")
  active("—", 165000, false)
  expect("router", "^WAN DHCP rebinding$")
  let outage = lab.subscription(en)
  expired(outage.data["network.status"])
  assert_true(page.locator("#apply").is_enabled())
  linux_wan()
  let before = check_dns(outage, page, en, false)
  ignore(renew(check=dual()))
  let recovery = lab.subscription(en)
  assert_eq(json(recovery.data["network.status"]["settings"]), json(leased))
  same_workers()
  upstream("next", "ready 198.51.100.1")
  active(b, 30000, false)
  live(second)
  ignore(check_dns(recovery, page, en, true, previous=before))
  linux_wan(ip=b, gateway="198.51.100.1", resolver="203.0.113.54")
  same_workers()
  if dual() {
    // No WAN change can rescue a replacement that missed the current pair.
    command("stop-lan-dns")
    live(second)
    let repaired = workers("dns-status")
    assert_true(
      @string.parse_int(repaired[0]) > 1 && repaired[0] != services[0],
    )
    assert_eq(repaired[1], services[1])
    assert_eq(workers("dhcp-status"), dhcp_before)
    linux_wan(ip=b, gateway="198.51.100.1", resolver="203.0.113.54")
    ignore(check_dns(lab.subscription(en), page, en, true))
  }
  let reader = lab.readers.last().unwrap().1
  let previous = reader.next()
  send("router", "kill-owner")
  ignore(
    @string.parse_int(
      read("router", "^init: kill-owner pid=").split("=").to_array()[1],
    ),
  )
  expect("router", "^routing ready ")
  live(second)
  linux_wan(ip=b, gateway="198.51.100.1", resolver="203.0.113.54")
  // Require the open dashboard to reconnect by itself before any reload.
  let resumed = @async.with_timeout(30000, () => {
    errdefer reader.report("WAN owner replacement", false)
    for ;; {
      if reader.current is Some(feed) && !feed.closed && feed.id != previous.id {
        while !feed.frames.is_empty() {
          let frame = feed.frames.remove(0)
          let net = frame_network(frame)
          if frame["type"].to_string() == "snapshot" &&
            !@js.is_undefined(net) &&
            json(net["controller"]) == Json::string("Current") &&
            json(net["wan"]["address"]) == Json::string(b) {
            return Subscription::{ feed, data: frame["data"], }
          }
        }
      }
      @async.sleep(15)
    }
  })
  let recovered = resumed.data["network.status"]
  assert_eq(json(recovered["settings"]), json(leased))
  assert_true(@js.is_undefined(recovered["trial_id"]))
  active(b, 30000, false)
  ignore(check_dns(resumed, page, en, true))
  upstream("off", "offline")
  send("router", "reboot")
  expect("router", "init: ready pid=1", timeout=240000)
  expect("router", "routing ready")
  ignore(renew())
  active("—", 60000, true)
  let waiting = lab.reload(en)
  assert_eq(json(waiting["settings"]), json(leased))
  assert_eq(json(waiting["uplink"]), { "state": "Waiting" })
  linux_wan()
  upstream("first", "ready 192.0.2.1")
  live(first)
  let current = lab.subscription(en)
  assert_eq(
    json(current.data["network.status"]["wan"]["address"]),
    Json::string(a),
  )
  upstream("reject", "ready 192.0.2.1")
  @async.with_timeout(90000, () => {
    expect(
      "upstream",
      "^uplink NAK address=192.0.2.40 server=192.0.2.1$",
      timeout=90000,
    )
    expect("router", "^WAN DHCP NAK$", timeout=90000)
    let invalid = frame_network(
      observe(current.feed, 90000, f => {
        let net = frame_network(f)
        !@js.is_undefined(net) &&
        net["uplink"]["state"].to_string() == "Expired"
      }),
    )
    assert_eq(json(invalid["wan"]["address"]), "")
  })
  active("192.0.2.50/24", 30000, false)
  linux_wan(ip="192.0.2.50/24", resolver=r)
  live("^probe source=192.0.2.50 destination=203.0.113.80$")
  mode(false)
  active("192.0.2.2/24", 30000, false)
  linux_wan(ip="192.0.2.2/24")
  live(fixed)
  let saved = lab.reload(en)
  assert_eq(json(saved["controller"]), "Current")
  assert_eq(json(saved["deadline"]), 0)
  assert_true(@js.is_undefined(saved["trial_id"]))
  assert_eq(json(saved["uplink"]["state"]), "Static")
  assert_eq(json(saved["settings"]), json(original))
  if profile() != "combined" {
    let address = client_lease(saved)
    let dns = workers("dns-status")
    let old = workers("dhcp-status")
    command("stop-lan-dhcp")
    live(fixed)
    assert_true(renew().has_prefix("lease=" + address + " "))
    let dhcp = workers("dhcp-status")
    assert_true(@string.parse_int(dhcp[0]) > 1 && dhcp[0] != old[0])
    assert_eq(workers("dns-status"), dns)
    command("pause-lan-dns")
    assert_true(renew().has_prefix("lease=" + address + " "))
    assert_eq(workers("dhcp-status"), dhcp)
    command("resume-lan-dns")
    live(fixed)
    assert_eq(client_lease(lab.reload(en)), address)
  }
}
