///|
test "enumeration is independent of ordering, carrier and optional SFP" {
  let devices = ["lan1", "wan", "eth1", "lan0", "lo", "lan3", "eth0", "lan2"]
  let slots = [
    (0, "eth0"),
    (1, "eth1"),
    (2, "wan"),
    (3, "lan0"),
    (4, "lan1"),
    (5, "lan2"),
    (6, "lan3"),
  ]
  assert_eq(@ports.r3_inventory(devices), Some(slots))
  assert_eq(
    @ports.r3_inventory(["lan4", ..devices]),
    Some([..slots, (7, "lan4")]),
  )
  for (_, missing) in slots {
    assert_eq(
      @ports.r3_inventory(devices.filter(name => name != missing)),
      None,
    )
  }
  assert_true(
    try {
      ignore(@ports.r3_inventory(["wan", ..devices]))
      false
    } catch {
      _ => true
    },
  )
}

///|
test "boot and service pairs stay explicit and isolated from the lab" {
  let layout = @ports.r3_layout()
  assert_eq(layout.wan, "wan")
  assert_eq(layout.bridge, "br-lan")
  assert_eq(layout.gateway, "lan0")
  assert_eq(layout.members, ["lan0", "lan1", "lan2", "lan3"])
  for name in [layout.bridge, "lan0"] {
    assert_true(@ports.r3_pair(layout.wan, name))
    assert_true(@ports.r3_lan(Some(name)))
    assert_false(@ports.dns_worker(layout.wan, name, "lab", Some(layout.wan)))
  }
  assert_true(@ports.r3_uplink(Some(layout.wan)))
  assert_false(@ports.r3_pair("wan", "br-home"))
  assert_false(@ports.r3_pair("lan1", layout.bridge))
  layout.members.clear()
  assert_eq(@ports.r3_layout().members.length(), 4)
}
