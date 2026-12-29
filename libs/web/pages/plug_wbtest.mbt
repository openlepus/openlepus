///|
test "plug compositions include only supported interfaces and service panels" {
  for mode in [Station, Setup, Lab, Dual] {
    let (html, sheet) = plug_assets(mode~)
    fn has(id : String) {
      html.contains(" id=\"\{id}\"")
    }
    assert_true(html.contains("Smart plug · OpenLepus Router"))
    assert_true(html.contains("智能插座"))
    for id in ["ssid", "signal", "channel", "auth", "resolver"] {
      assert_eq(has(id), mode is (Station | Dual))
    }
    for id in ["hotspot", "nat-used", "nat-tcp", "nat-udp", "nat-evicted"] {
      assert_eq(has(id), mode is Dual)
    }
    assert_eq(has("lan-ip"), mode is (Setup | Lab | Dual))
    assert_eq(has("wan-ip"), mode is (Station | Lab | Dual))
    assert_eq(has("ap-ip"), mode is Dual)
    for id in ["client", "client-details", "server", "lease-time", "lease-left"] {
      assert_eq(has(id), mode is (Station | Lab | Dual))
    }
    for
      id in [
        "pool", "lease-empty", "leases", "lease-details", "lease-row", "lease-count",
        "pool-time", "record", "answers",
      ] {
      assert_eq(has(id), mode is (Setup | Lab | Dual))
    }
    for
      id in [
        "mdns", "processor", "power-panel", "bar", "traffic-plot", "management",
        "download-volume", "upload-volume",
      ] {
      assert_true(has(id))
    }
    assert_false(has("lease-toggle"))
    assert_true(sheet.contains("#toggle"))
  }
}
