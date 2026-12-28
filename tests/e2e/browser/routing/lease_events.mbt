///|
async fn lease_events(lab : Lab) -> Unit {
  let page = lab.connect()
  let profile = control("profile")
  let native = profile is ("native" | "dhcp")
  let draft = "10.42.0.116"
  assert_eq(page.call_probe("leaseDraft", args=[Json::string(draft)]), true)
  let rounds = @string.parse_int(
    @env.get_env_var("OPENLEPUS_LEASE_SAMPLES").unwrap_or("1"),
  )
  assert_true(rounds >= 1 && rounds <= 30)
  let mac = "52:54:00:00:13:2a"
  let pages = [page]
  for readers in [1, 2] {
    if readers == 2 {
      pages.push(lab.second(page))
    }
    let view = pages.last().unwrap()
    for n in 0..<rounds {
      let hostname = "peer-\{readers}-\{n}"
      act("offer " + hostname)
      assert_eq(
        view.call_probe("watchLease", args=[Json::string(mac), true]),
        true,
      )
      act("request")
      let row = view.read_global("nextLease")
      let address = control("observed")
      assert_eq(row, [Json::string(hostname), Json::string(address)])
      if readers == 2 && n == rounds - 1 {
        page.locator("#leases", has_text=mac).wait_for()
        send("router", "restart")
        page.locator("#status[data-state=stale]").wait_for()
        expect("router", "^init: started pid=")
        page.locator("#status[data-state=fresh]").wait_for()
        let net = lab.reload(view)
        let leases : FixedArray[@js.Any] = net["leases"].cast()
        let restored = leases
          .iter()
          .filter(l => l["mac"].to_string() == mac)
          .to_array()
        assert_eq(restored.length(), 1)
        assert_eq(restored[0]["name"].to_string(), hostname)
        assert_eq(restored[0]["address"].to_string(), address)
        if native {
          assert_eq(json(net["dhcp"]["storage"]), "Ready")
          assert_eq(json(net["dhcp"]["pool"]["bound"]), 2)
          assert_eq(json(net["dhcp"]["pool"]["available"]), 49)
        } else {
          assert_true(@js.is_null(net["dhcp"]) || @js.is_undefined(net["dhcp"]))
        }
        assert_eq(page.locator("#set-first").input_value(), draft)
        live(translated)
      }
      assert_eq(
        view.call_probe("watchLease", args=[Json::string(mac), false]),
        true,
      )
      act("release")
      assert_eq(view.read_global("nextLease"), true)
      act("released")
      for p in pages {
        p.locator("#lease-count:text-is('1')").wait_for()
      }
    }
  }
  if native {
    act("expire")
    for p in pages {
      p.locator("#leases", has_text=mac).wait_for()
    }
    for p in pages {
      p.locator("#lease-count:text-is('1')").wait_for(timeout=15000)
      assert_false(p.locator("#leases").inner_text().contains(mac))
      p
      .locator(
        "#dhcp-status > span:first-child:has-text('50 of 51 available'),#dhcp-status > span:first-child:has-text('可用 50 / 51')",
      )
      .wait_for()
    }
  }
  live(translated)
}
