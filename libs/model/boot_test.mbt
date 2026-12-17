///|
test "boot roles preserve the defined slot names and never accept a third write target" {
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
test "a network snapshot keeps missing controller and health observations distinct" {
  let status : @model.NetworkSample = @json.from_json({
    "slot": "R",
    "release": "lab",
    "trial": false,
    "wan": { "address": "192.0.2.2/24", "rx": "15", "tx": "10" },
    "lan": { "address": "10.42.0.1/24", "rx": "10", "tx": "15" },
    "online": true,
    "leases": [],
    "settings": @json.to_json(@model.Settings::initial()),
    "deadline": 0,
  })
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
