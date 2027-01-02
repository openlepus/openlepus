///|
fn health(net : @js.Any, service : String) -> @js.Any raise {
  let items : FixedArray[@js.Any] = net["health"].cast()
  for item in items {
    if item["service"].to_string() == service {
      return item
    }
  }
  fail("missing service " + service)
}

///|
fn keys(item : @js.Any) -> Array[String] {
  let names : FixedArray[String] = @js.global_this()["Object"]
    ._call("keys", [item])
    .cast()
  let fields = names[:].to_owned()
  fields.sort()
  fields
}

///|
fn verify_dns(net : @js.Any, lan : String, radio : String) -> Unit raise {
  let counts = [
    "queries", "cache_hits", "local_hits", "capacity_rejections", "forwarded", "timeouts",
    "servfail", "refused", "other_failures", "alternate_attempts", "alternate_successes",
  ]
  let fields = [
    "at", "readiness", "local_only", "has_resolver", "upstream", "upstream_at", ..counts,
  ]
  for
    (name, condition, local_only) in [
      ("wired", lan, false),
      ("wireless", radio, true),
    ] {
    let report = net["dns"][name]
    if condition is ("Unknown" | "Disabled") {
      assert_true(@js.is_undefined(report))
      continue
    }
    if condition == "TimedOut" && @js.is_undefined(report) {
      continue
    }
    assert_eq(report["readiness"].to_string(), condition)
    assert_eq(json(report["local_only"]), if local_only { true } else { false })
    assert_eq(
      json(report["has_resolver"]),
      if local_only {
        false
      } else {
        true
      },
    )
    for key in keys(report) {
      assert_true(fields.contains(key))
    }
    for key in counts {
      assert_true(number(report[key]) >= 0L)
    }
    let age = number(net["evidence"]["sampled_at"]) - number(report["at"])
    assert_true(age >= 0L && age < 6L)
    if local_only {
      assert_eq(json(report["capacity_rejections"]), "0")
      assert_true(
        @js.is_undefined(report["upstream"]) &&
        @js.is_undefined(report["upstream_at"]),
      )
    }
  }
}

///|
async fn Lab::dns(
  self : Lab,
  en : @pw.Page,
  lan~ : String = "Ready",
  radio~ : String = "Ready",
  recovery? : (String, Int64),
) -> @js.Any {
  let stream = self.subscription(en)
  let after = number(stream.data["network.status"]["evidence"]["sampled_at"])
  let frame = observe(stream.feed, 45000, f => {
    let net = frame_network(f)
    if @js.is_undefined(net) {
      return false
    }
    for
      (service, expected, name) in [
        ("LanDhcpDns", lan, "wired"),
        ("WirelessDhcpDns", radio, "wireless"),
      ] {
      let item = health(net, service)
      // The stop acknowledgement can precede the supervisor's repair.
      // A fresh probe alone can still describe the retiring process.
      if recovery is Some((target, count)) &&
        target == service &&
        number(item["repairs"]) < count {
        return false
      }
      if item["condition"].to_string() != expected ||
        number(item["at"]) <= after {
        return false
      }
      if dual() && expected == "Ready" {
        if @js.is_undefined(net["dns"]) {
          return false
        }
        let sample = net["dns"][name]
        if @js.is_undefined(sample) ||
          sample["readiness"].to_string() != "Ready" ||
          number(sample["at"]) <= after {
          return false
        }
      }
    }
    true
  })
  let net = frame_network(frame)
  assert_eq(json(net["controller"]), "Current")
  if dual() {
    verify_dns(net, lan, radio)
  }
  let items : FixedArray[@js.Any] = net["health"].cast()
  for item in items {
    check_keys(item, ["at", "condition", "repairs", "service"])
    assert_true(
      number(item["at"]) >= 0L &&
      number(item["at"]) <= number(net["evidence"]["sampled_at"]),
    )
  }
  net
}

///|
/// Summarize only the retained frames. Never print a trial ID or settings.
fn wireless_trace(frames : Array[@js.Any]) -> String {
  fn reading(value : @js.Any) -> UInt64? {
    if @js.is_undefined(value) || @js.is_null(value) {
      return None
    }
    Some(@string.parse_uint64(value.to_string())) catch {
      _ => None
    }
  }
  let mut apply = false
  let mut trial = false
  let mut ended = false
  let mut revision = "unknown"
  let mut station = "unknown"
  let mut target = "unknown"
  for frame in frames {
    let net = frame_network(frame)
    if @js.is_undefined(net) || @js.is_null(net) {
      continue
    }
    revision = reading(frame["revision"])
      .map(n => n.to_string())
      .unwrap_or("unknown")
    let request = net["wireless_request"]
    if !@js.is_undefined(request) &&
      !@js.is_null(request) &&
      request.to_string() == "Apply" {
      apply = true
    }
    let radio = net["wireless"]
    if @js.is_undefined(radio) || @js.is_null(radio) {
      continue
    }
    if !@js.is_undefined(radio["ssid"]) && !@js.is_null(radio["ssid"]) {
      target = (radio["ssid"].to_string() == LAB_SSID).to_string()
    }
    let stations = radio["stations"]
    if !@js.is_undefined(stations) && !@js.is_null(stations) {
      station = reading(stations["length"])
        .map(n => (n > 0UL).to_string())
        .unwrap_or("unknown")
    }
    guard reading(radio["deadline"]) is Some(deadline) else { continue }
    if deadline > 0UL {
      trial = true
    } else if trial && deadline == 0UL {
      ended = true
    }
  }
  "revision=\{revision} apply=\{apply} trial=\{trial} ended=\{ended} target=\{target} station=\{station}"
}

///|
fn Lab::report_wireless(self : Lab, page : @pw.Page) -> Unit {
  for (view, reader) in self.readers {
    let role = if physical_equal(view, page) { "observed" } else { "peer" }
    if reader.current is Some(feed) {
      println("\{role} closed=\{feed.closed} " + wireless_trace(feed.frames))
    } else {
      println("\{role} no stream")
    }
  }
}

///|
async fn services(lab : Lab) -> Unit {
  let page = lab.connect()
  let en = lab.second(page)
  let baseline = lab.dns(en)
  if dual() {
    for name in ["wired", "wireless"] {
      let report = baseline["dns"][name]
      let hits = number(report["local_hits"])
      assert_true(hits > 0L && number(report["queries"]) >= hits)
    }
  }
  let address = client_lease(baseline)
  let initial = workers("dns-status")
  let leases = workers("sample")
  for pid in initial + leases {
    assert_true(@string.parse_int(pid) > 1)
  }
  let combined = profile() == "combined"
  if combined {
    assert_eq(leases, initial[:2].to_owned())
  } else {
    let ids = [initial[0], initial[1], leases[0], leases[1]]
    for i, pid in ids {
      for j in 0..<i {
        assert_true(pid != ids[j])
      }
    }
  }
  let repaired : Array[String] = []
  fn repairs(net : @js.Any, service : String) -> Int64 raise {
    number(health(net, service)["repairs"])
  }
  fn expected_repairs(service : String) -> Int64 raise {
    let mut expected = repairs(baseline, service)
    for role in repaired {
      if role == service {
        expected += 1L
      }
    }
    expected
  }
  fn verify(net : @js.Any) -> Unit raise {
    for field in ["settings", "storage"] {
      assert_eq(json(net[field]), json(baseline[field]))
    }
    assert_eq(client_lease(net), address)
    assert_eq(json(net["wireless"]["ssid"]), json(baseline["wireless"]["ssid"]))
    let items : FixedArray[@js.Any] = baseline["health"].cast()
    for item in items {
      let service = item["service"].to_string()
      let actual = repairs(net, service)
      let expected = expected_repairs(service)
      assert_eq(
        actual,
        expected,
        msg="\{service} repairs: expected \{expected}, observed \{actual}",
      )
    }
  }
  for
    (pause, restore, condition, zh, english) in [
      (
        "pause-lan-dns", "resume-lan-dns", "TimedOut", "有线 DNS 检查超时",
        "wired DNS check timed out",
      ),
      (
        "hide-lan-pid", "restore-lan-pid", "Unknown", "暂时无法确认有线 DHCP 和 DNS",
        "Could not check Wired DHCP and DNS",
      ),
    ] {
    command(pause)
    verify(lab.dns(en, lan=condition))
    page.locator("#service-health", has_text=zh).wait_for()
    en.locator("#service-health", has_text=english).wait_for()
    assert_true(page.locator("#apply").is_enabled())
    command(restore)
    verify(lab.dns(en))
    assert_eq(workers("dns-status"), initial)
    live(translated)
  }
  send("upstream", "poweroff")
  page.locator("#wan-link[data-state=down]").wait_for()
  verify(lab.dns(en))
  assert_eq(workers("dns-status"), initial)
  let dns = initial.copy()
  let dhcp = leases.copy()
  if dual() {
    // Unlike the brief pause above, leave this worker stopped. No client
    // may resume it or request a restart on the supervisor’s behalf.
    command("pause-lan-dns")
    verify(lab.dns(en, lan="TimedOut"))
    repaired.push("LanDhcpDns")
    verify(lab.dns(en, recovery=("LanDhcpDns", expected_repairs("LanDhcpDns"))))
    let after = workers("dns-status")
    assert_true(@string.parse_int(after[0]) > 1 && after[0] != dns[0])
    dns[0] = after[0]
    assert_eq(after, dns)
    assert_eq(workers("dhcp-status"), dhcp)
  }
  for kind in (if combined { ["dns"] } else { ["dns", "dhcp"] }) {
    for i, role in ["lan", "radio"] {
      let stop = "stop-" + role + "-" + kind
      if role == "lan" && (combined || kind == "dhcp") {
        let feed = lab.subscription(page).feed
        feed.frames.clear()
        command(stop)
        let current = frame_network(
          observe(feed, 45000, f => {
            let net = frame_network(f)
            f["type"].to_string() == "snapshot" &&
            !@js.is_undefined(net) &&
            number(net["leases"]["length"]) == 1L &&
            (
              !(profile() is ("dhcp" | "native")) ||
              (
                !@js.is_undefined(net["dhcp"]) &&
                net["dhcp"]["storage"].to_string() == "Ready"
              )
            )
          }),
        )
        assert_eq(client_lease(current), address)
        check_keys(current["leases"]["0"], ["address", "expires", "mac", "name"])
        for key in ["settings", "deadline", "dhcp"] {
          if @js.is_undefined(baseline[key]) {
            assert_true(@js.is_undefined(current[key]))
          } else {
            assert_eq(json(current[key]), json(baseline[key]))
          }
        }
      } else {
        command(stop)
      }
      let target = if i == 0 { "LanDhcpDns" } else { "WirelessDhcpDns" }
      repaired.push(target)
      verify(lab.dns(en, recovery=(target, expected_repairs(target))))
      let after = workers(kind + "-status")
      let before = if kind == "dns" { dns } else { dhcp }
      assert_true(@string.parse_int(after[i]) > 1 && after[i] != before[i])
      before[i] = after[i]
      assert_eq(after, before)
      if !combined {
        if kind == "dns" {
          assert_eq(workers("dhcp-status"), dhcp)
        } else {
          assert_eq(workers("dns-status"), dns)
        }
      }
      command("owner-status")
    }
    if kind == "dns" {
      verify(lab.dns(en))
    }
  }
  assert_eq(page.locator("#service-health").text_content(), Some(""))
  async fn radio(enabled : Bool) -> Unit {
    let body = @js.from_entries([
      ("enabled", @js.any(enabled)),
      ("ssid", baseline["wireless"]["ssid"]),
      ("password", @js.any("")),
    ])
    // No active consumers here. Exclude the preceding trial from diagnostics.
    for (_, reader) in lab.readers {
      if reader.current is Some(feed) {
        feed.frames.clear()
      }
    }
    submit(page, "wireless", body)
    {
      errdefer @async.protect_from_cancel(() => {
        println("wireless confirmation failed enabled=\{enabled}")
        lab.report_wireless(page)
        async fn visible(selector : String) -> String {
          page.locator(selector).is_visible().to_string() catch {
            _ => "unknown"
          }
        }
        let shown = visible("#wifi-confirm")
        let ready = visible("#wifi-confirm:enabled")
        println(
          "confirmation at failure visible=\{shown} enabled_and_visible=\{ready}",
        )
      })
      page.locator("#wifi-confirm:enabled").click(timeout=40000)
    }
    if enabled {
      expect("router", "^station DHCP ready$")
    }
    page.locator("#wifi-result", has_text="无线设置已保存").wait_for()
  }
  radio(false)
  let disabled = lab.dns(en, radio="Disabled")
  assert_eq(json(disabled["wireless"]["enabled"]), false)
  assert_eq(en.locator("#service-health").text_content(), Some(""))
  command("stop-radio-dns")
  let off = lab.dns(en, radio="Disabled")
  assert_eq(
    repairs(off, "WirelessDhcpDns"),
    repairs(disabled, "WirelessDhcpDns"),
  )
  assert_eq(workers("dns-status")[1], "0")
  radio(true)
  let enabled = lab.dns(en)
  assert_eq(json(enabled["wireless"]["stations"]["length"]), 1)
  assert_eq(json(enabled["settings"]), json(baseline["settings"]))
  assert_eq(
    repairs(enabled, "WirelessDhcpDns"),
    repairs(off, "WirelessDhcpDns"),
  )
  command("owner-status")
}

///|
fn check_keys(item : @js.Any, expected : Array[String]) -> Unit raise {
  expected.sort()
  assert_eq(keys(item), expected)
}
