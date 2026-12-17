///|
test "commands use named topics and preserve order" {
  assert_eq(@model.WS_PATH, "/api/v1/ws")
  let text =
    #|{"type":"subscribe","topics":["system.hostname","system.uptime","system.memory"]}
  let command : @model.Command = Subscribe([Hostname, Uptime, Memory])
  assert_true(@model.decode_command(text) == command)
  assert_true(@json.parse(command.encode()) == @json.parse(text))
  let remove : @model.Command = Unsubscribe([Memory])
  assert_true(@model.decode_command(remove.encode()) == remove)
  let refresh : @model.Command = Refresh
  assert_true(@model.decode_command(refresh.encode()) == refresh)
}

///|
test "snapshots preserve 64-bit counters, updates omit unchanged readings" {
  let text =
    #|{"type":"snapshot","revision":"18446744073709551615","data":{
    #|  "system.hostname":"openlepus-demo",
    #|  "system.uptime":"125",
    #|  "system.memory":{"total_bytes":"8589934592","available_bytes":"6442450944"}
    #|}}
  let readings : @model.Values = {
    hostname: Some("openlepus-demo"),
    uptime_seconds: Some(125UL),
    network: None,
    maintenance: None,
    memory: Some({ total_bytes: 8589934592UL, available_bytes: 6442450944UL, }),
  }
  let snapshot : @model.Frame = Snapshot(18446744073709551615UL, readings)
  assert_true(@model.decode_frame(text) == snapshot)
  assert_true(@json.parse(snapshot.encode()) == @json.parse(text))
  let uptime : @model.Values = {
    hostname: None,
    uptime_seconds: Some(0UL),
    network: None,
    maintenance: None,
    memory: None,
  }
  let update : @model.Frame = Update(2UL, uptime)
  let delta =
    #|{"type":"update","revision":"2","data":{"system.uptime":"0"}}
  assert_true(@model.decode_frame(delta) == update)
  assert_true(@json.parse(update.encode()) == @json.parse(delta))
  let selected : @model.Frame = Snapshot(1UL, uptime)
  assert_true(@model.decode_frame(selected.encode()) == selected)
}

///|
test "control frames have no data or revision" {
  let heartbeat : @model.Frame = Heartbeat
  let failure : @model.Frame = Unavailable
  assert_eq(heartbeat.encode(), "{\"type\":\"heartbeat\"}")
  assert_eq(failure.encode(), "{\"type\":\"unavailable\"}")
  assert_true(@model.decode_frame(heartbeat.encode()) == heartbeat)
  assert_true(@model.decode_frame(failure.encode()) == failure)
}

///|
test "history carries a view ID and independent typed windows" {
  for command in [@model.Command::WatchHistory(2UL), UnwatchHistory] {
    assert_eq(@model.decode_command(command.encode()), command)
  }
  let unavailable : @model.Frame = History(2UL, None)
  assert_eq(@model.decode_frame(unavailable.encode()), unavailable)
  let window : @model.JournalWindow = {
    writer: Network,
    boot: "01234567-1234-4567-89ab-0123456789ab",
    generation: "12345678-1234-4567-89ab-0123456789ab",
    entries: [],
    evicted: 0,
    dropped: 0,
    failures: 0,
    stale: false,
  }
  let other = { ..window, writer: Manager, stale: true, }
  let journal : @model.Journal = {
    network: Some(window),
    manager: Some(other),
  }
  for pair in [journal, { ..journal, network: None, }] {
    let frame : @model.Frame = History(2UL, Some(pair))
    let text = frame.encode()
    assert_false(text.contains("revision"))
    assert_eq(@model.decode_frame(text), frame)
    reject_frame(text.replace(old="\"watch\":\"2\"", new="\"watch\":\"0\""))
    reject_frame(
      text.replace(old="\"stale\":", new="\"password\":\"private\",\"stale\":"),
    )
  }
  for
    bad in [
      { ..journal, network: Some(other), },
      { ..journal, manager: Some({ ..other, boot: other.generation, }), },
      { network: None, manager: None, },
    ] {
    reject_frame(@model.Frame::History(2UL, Some(bad)).encode())
  }
}

///|
test "empty, mistyped and unknown topics reject the entire command" {
  let invalid : Array[Json] = [
    { "type": "invalid" },
    { "type": "subscribe" },
    { "type": "subscribe", "topics": [] },
    { "type": "unsubscribe", "topics": [""] },
    { "type": "subscribe", "topics": ["system.uptime", "unknown"] },
    { "type": "subscribe", "topics": [42] },
    { "type": "unsubscribe", "topics": "system.memory" },
    { "type": "refresh", "topics": ["system.hostname"] },
    { "type": "watch-history" },
    { "type": "watch-history", "watch": "0" },
    { "type": "watch-history", "watch": 1 },
    { "type": "unwatch-history", "watch": "1" },
  ]
  for cmd in invalid {
    try @model.decode_command(cmd.stringify()) catch {
      _ => ()
    } noraise {
      _ => fail("accepted invalid command")
    }
  }
}

///|
fn reject_frame(text : String) -> Unit raise {
  try @model.decode_frame(text) catch {
    _ => ()
  } noraise {
    _ => fail("accepted invalid frame: \{text}")
  }
}

///|
test "invalid payloads never become partial updates" {
  reject_frame("{")
  reject_frame("[]")
  reject_frame("{\"type\":\"heartbeat\",\"type\":\"unavailable\"}")
  reject_frame("{\"type\":\"heartbeat\",\"revision\":\"0\"}")
  let invalid : Array[Json] = [
    Json::empty_object(),
    { "system.uptime": "1", "future": "unknown" },
    { "system.hostname": " " },
    { "system.hostname": false },
    { "system.uptime": 1 },
    { "system.memory": { "total_bytes": "1" } },
    { "system.memory": { "total_bytes": "1", "available_bytes": "2" } },
    { "system.memory": { "total_bytes": 5, "available_bytes": "2" } },
    { "system.memory": { "total_bytes": "5", "available_bytes": "1_0" } },
  ]
  for data in invalid {
    let frame : Json = { "type": "update", "revision": "1", "data": data }
    reject_frame(frame.stringify())
  }
}

///|
test "revisions and uptime require full precision decimal strings" {
  let frame =
    #|{"type":"snapshot","revision":"1","data":{"system.uptime":"2"}}
  reject_frame(frame.replace(old="\"1\"", new="1"))
  for bad in ["", "-1", " 2", "0x10", "1_0", "18446744073709551616"] {
    reject_frame(frame.replace(old="1", new=bad))
    reject_frame(frame.replace(old="2", new=bad))
  }
}

///|
test "maintenance is opt-in, typed and bounded" {
  let command : @model.Command = Subscribe([Maintenance])
  assert_eq(@model.decode_command(command.encode()), command)
  assert_true(command.encode().contains("system.maintenance"))
  for
    stage in [
      @model.Maintenance::Idle,
      Receiving,
      Writing(percent=0),
      Writing(percent=100),
      Verifying,
      Confirming,
      Restarting,
      Resetting,
    ] {
    let progress : @model.Frame = Progress(7UL, stage)
    assert_eq(@model.decode_frame(progress.encode()), progress)
    assert_false(progress.encode().contains("revision"))
    let frame : @model.Frame = Update(2UL, {
      hostname: None,
      uptime_seconds: None,
      memory: None,
      network: None,
      maintenance: Some(stage),
    })
    assert_eq(@model.decode_frame(frame.encode()), frame)
  }
  reject_frame(@model.Frame::Progress(0UL, Idle).encode())
  reject_frame(
    (
      #|{"type":"progress","watch":"7","stage":"Idle","revision":"4"}
    ),
  )
  for percent in [-1, 101] {
    reject_frame(@model.Frame::Progress(7UL, Writing(percent~)).encode())
    let invalid : @model.Frame = Update(2UL, {
      hostname: None,
      uptime_seconds: None,
      memory: None,
      network: None,
      maintenance: Some(Writing(percent~)),
    })
    try @model.decode_frame(invalid.encode()) catch {
      InvalidResponse => continue
      _ => fail("unexpected error")
    } noraise {
      _ => fail("out-of-range progress")
    }
  }
}
