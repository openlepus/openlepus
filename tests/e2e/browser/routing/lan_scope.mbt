///|
async fn lan_scope(lab : Lab, shared : Bool) -> Unit {
  let page = lab.connect(shared~)
  async fn radio(enabled : Bool) {
    page.locator("#wifi-toggle").click()
    page.locator("#wifi-enabled").set_checked(enabled)
    page.locator("#wifi-apply").click()
    page.locator("#wifi-confirm:enabled").click()
    page.locator("#wifi-result", has_text="无线设置已保存").wait_for()
    let state = lab.reload(page)
    assert_eq(json(state["wireless"]["enabled"]), Json::boolean(enabled))
    assert_eq(
      number(state["wireless"]["stations"]["length"]),
      if enabled {
        1L
      } else {
        0L
      },
    )
    state
  }
  fn bindings(state : @js.Any) -> Array[(String, String, String)] raise {
    let leases : FixedArray[@js.Any] = state["leases"].cast()
    let result = []
    for row in leases {
      assert_true(
        number(row["expires"]) > number(state["evidence"]["wired_dhcp_epoch"]),
      )
      result.push(
        (
          row["mac"].to_string(),
          row["address"].to_string(),
          row["name"].to_string(),
        ),
      )
    }
    result
  }
  fn mac(state : @js.Any, ip : String) -> String raise {
    for row in bindings(state) {
      if row.1 == ip {
        return row.0
      }
    }
    fail("lease missing for " + ip)
  }
  let initial = lab.reload(page)
  assert_eq(json(initial["settings"]), @json.parse(control("settings")))
  assert_eq(json(initial["wireless"]["stations"]["length"]), 1)
  let station = initial["wireless"]["stations"]["0"].to_string()
  let leases = bindings(initial)
  let wired = leases
    .iter()
    .filter(row => row.2 == "openlepus-client")
    .to_array()
  assert_eq(wired.length(), 1)
  assert_eq(wired[0].0, "52:54:00:00:02:02")
  let address = control("station")
  assert_not_eq(address, wired[0].1)
  assert_eq(leases.length(), if shared { 2 } else { 1 })
  if shared {
    assert_eq(mac(initial, address), station)
    assert_true(
      @js.is_undefined(initial["wireless_subnet"]) ||
      @js.is_undefined(initial["wireless_subnet"]["address"]),
    )
    assert_eq(bindings(radio(false)), leases)
    act("unchanged")
    live(translated)
  } else {
    assert_false(leases.any(row => row.0 == station))
    assert_eq(json(initial["wireless_subnet"]["address"]), "10.43.0.1")
  }
  let retained = control("move " + station)
  let mobile = "52:54:00:00:13:33"
  assert_eq(mac(lab.reload(page), retained), mobile)
  let all = control("fill").split(" ").map(v => v.to_owned()).to_array()
  all.push(wired[0].1)
  all.sort()
  assert_eq(all.length(), 6)
  for i in 1..<6 {
    assert_not_eq(all[i - 1], all[i])
  }
  let full = lab.reload(page)
  assert_eq(json(full["dhcp"]["pool"]["available"]), 0)
  assert_eq(json(full["dhcp"]["pool"]["bound"]), 6)
  let actual = bindings(full).map(row => row.1)
  actual.sort()
  assert_eq(actual, all)
  page
  .locator("#dhcp-status > span:first-child", has_text="可用 1 / 6")
  .wait_for(timeout=16000)
  act("reuse")
  if !shared {
    act("restart-radio")
    ignore(radio(false))
  }
  let restored = radio(true)
  act("restored")
  assert_eq(mac(restored, retained), if shared { station } else { mobile })
  assert_eq(json(restored["dhcp"]["pool"]["bound"]), 6)
  act("unchanged")
  live(translated)
}
