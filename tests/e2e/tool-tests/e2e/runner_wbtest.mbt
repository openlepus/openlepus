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
  assert_eq(select("dedicated-rescue", []).moon[0][3:4].to_owned(), [
    "rescue/rescue_test.mbt",
  ])
  let ui = select("browser", []).moon
  assert_eq(ui.length(), 7)
  assert_eq(ui[0][2:4].to_owned(), ["build", "ui/probe"])
  assert_eq(ui[3][3], "ui/reservation_ui_test.mbt")
  assert_eq(ui[4][1], "apps/dashboard/switch")
  assert_eq(ui[5][2], "apps/dashboard/switch/page.mbtx")
  assert_eq(ui[6][3], "ui/static_ui_test.mbt")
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

///|
test "offline media groups partition the serial suite and preserve filters" {
  let options = ["--filter", "*repair*"]
  let files = ["media", "media_refusal", "media_retry", "media_repair"]
  let groups = [
    "media-validation", "media-refusal", "media-retry", "media-repair",
  ]
  let serial = select("media", options[:]).moon
  assert_eq(serial.length(), files.length())
  assert_eq(
    serial,
    [
      ..select("media-checks", options[:]).moon,
      ..select("media-writes", options[:]).moon,
    ],
  )
  for i, name in groups {
    let shard = select(name, options[:]).moon
    assert_eq(shard, [serial[i]])
    assert_eq(serial[i][3], "firmware/" + files[i] + "_test.mbt")
    assert_eq(serial[i][6:].to_owned(), ["--deny-warn", "--filter", "*repair*"])
  }
}

///|
test "CI checks dashboard boots separately from the host trace parser" {
  assert_eq(select("bpi-r3-dashboard", []).moon, [
    host_test(["bpi_r3/dashboard_test.mbt"], []),
  ])
  assert_eq(
    select("board", []).moon,
    [
      host_test(["bpi_r3/dashboard_test.mbt", "bpi_r3/trace"], []),
      ..select("bpi-r3-lan", []).moon,
    ],
  )
}
