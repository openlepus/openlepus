///|
test "boot roles preserve legacy slot names and never accept a third write target" {
  for
    (slot, name) in [
      (@model.BootSlot::System(A), "A"),
      (System(B), "B"),
      (Recovery, "R"),
    ] {
    assert_eq(slot.name(), name)
    assert_eq(@model.BootSlot::parse(name), Some(slot))
    assert_eq(@json.ToJson::to_json(slot), Json::string(name))
    let decoded : @model.BootSlot = @json.from_json(Json::string(name))
    assert_eq(decoded, slot)
    if slot is System(active) {
      assert_false(active.other() == active)
      assert_eq(active.other().other(), active)
    }
  }
  for name in ["", "X", "a", "Recovery", "A "] {
    assert_eq(@model.BootSlot::parse(name), None)
    try @json.from_json(Json::string(name)) catch {
      _ => ()
    } noraise {
      (_ : @model.BootSlot) => fail("unexpected boot slot")
    }
  }
}

///|
test "network snapshots from before health reporting remain readable" {
  let port : Json = { "address": "10.42.0.1/24", "rx": "10", "tx": "15" }
  let previous : Json = {
    "slot": "R",
    "release": "lab",
    "trial": false,
    "wan": port,
    "lan": port,
    "online": true,
    "leases": [],
    "settings": {
      "wan": "192.0.2.2",
      "gateway": "192.0.2.1",
      "lan": "10.42.0.1",
      "first": "10.42.0.100",
      "last": "10.42.0.150",
      "allow_http": true,
    },
    "deadline": 0,
  }
  let status : @model.NetworkSample = @json.from_json(previous)
  assert_eq(status.controller, None)
  assert_eq(status.storage, None)
  assert_eq(status.evidence, None)
  assert_eq(status.health, None)
  assert_eq(status.traffic, None)
  assert_eq(status.wireless, None)
  assert_eq(status.wireless_subnet, None)
  assert_eq(status.settings, @model.Settings::initial())
  assert_eq(status.slot, Some(Recovery))
  for controller in [None, Some(@model.ControllerState::Current), Some(Stale)] {
    let values : @model.Values = {
      network: Some({ ..status, controller, }),
      uptime_seconds: Some(20UL),
      maintenance: Some(Idle),
      hostname: None,
      memory: None,
    }
    let frame : @model.Frame = Snapshot(1UL, values)
    let encoded = frame.encode()
    assert_eq(@model.decode_frame(encoded), frame)
    assert_false(encoded.contains("pid") || encoded.contains("started"))
    if controller == Some(Current) {
      try
        @model.decode_frame(encoded.replace(old="Current", new="Unrecognized"))
      catch {
        _ => ()
      } noraise {
        _ => fail("unknown controller state accepted")
      }
    }
  }
}
