///|
test "profile selections preserve case filters and execution order" {
  assert_eq(
    select("guest-quick", []).moon,
    [..select("guest", []).moon, ..select("routing", []).moon],
  )
  assert_eq(
    select("storage", []).moon,
    select("routing", ["--filter", "settings storage faults*"]).moon,
  )
  assert_eq(
    select("routing", ["--test-name-pattern=WAN DHCP|wired device"]).moon,
    [
      ..select("routing", ["--filter", "*WAN DHCP*"]).moon,
      ..select("routing", ["--filter", "*wired device*"]).moon,
    ],
  )
  let reference = select("lab-reference", []).moon
  assert_eq(reference.length(), 3)
  assert_eq(
    reference[2],
    select("firmware", ["--filter", "*factory reset*"]).moon[0],
  )
}

///|
test "browser groups prepare the probe once and distinguish simulated and wired reservations" {
  assert_eq(select("dashboard-feed", []).moon[0][3:5].to_owned(), [
    "routing/subscription_wbtest.mbt", "routing/response_wbtest.mbt",
  ])
  assert_eq(select("dedicated-rescue", []).moon[0][3:5].to_owned(), [
    "lab/forwarding_wbtest.mbt", "rescue/rescue_test.mbt",
  ])
  let ui = select("browser", []).moon
  assert_eq(ui.length(), 4)
  assert_eq(ui[0][2:4].to_owned(), ["build", "ui/probe"])
  assert_eq(ui[3][3], "ui/reservation_ui_test.mbt")
  assert_eq(
    select("reservations", []).moon[0][3],
    "lan/reservation_ui_test.mbt",
  )
}

///|
test "external labs keep their own working directories and unknown suites fail" {
  assert_eq(select("switch-web", ["switch.elf"]).moon[0][1], "../e2e/host")
  assert_eq(
    select("freebsd-router", ["/repo"]).moon[0][1],
    "/repo/tests/e2e/host",
  )
  assert_eq(select("prepare-layouts", ["--native"]).moon, [
    [
      "run", "tools/service-experiments.mbtx", "--", "prepare-layouts", "--native",
    ],
  ])
  let rejected = try {
    ignore(select("unregistered-suite", []))
    false
  } catch {
    _ => true
  }
  assert_true(rejected)
}
