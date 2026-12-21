///|
test "process snapshots round trip without numeric precision loss" {
  let sample : @model.ProcessSnapshot = {
    processes: [
      {
        process: {
          pid: "42",
          parent: "1",
          state: "S",
          name: "dnsd",
          rss_kib: Some(9007199254740993UL),
        },
        role: Some("dnsd"),
      },
      {
        process: {
          pid: "2",
          parent: "0",
          state: "I",
          name: "worker",
          rss_kib: None,
        },
        role: None,
      },
    ],
  }
  let encoded = sample.encode()
  assert_true(encoded.contains("\"9007199254740993\""))
  assert_eq(@model.ProcessSnapshot::decode(encoded), sample)
}

///|
test "process snapshots reject malformed or oversized data" {
  for
    body in [
      "{}", "{\"processes\":[],\"processes\":[]}", "{\"processes\":[{\"pid\":\"1x\",\"parent\":\"0\",\"state\":\"S\",\"name\":\"x\",\"rss_kib\":null,\"role\":null}]}",
      "{\"processes\":[{\"pid\":\"1\",\"parent\":\"0\",\"state\":\"S\",\"name\":\"x\",\"rss_kib\":\"1_2\",\"role\":null}]}",
      "{\"processes\":[{\"pid\":\"1\",\"parent\":\"0\",\"state\":\"S\",\"name\":\"x\",\"rss_kib\":null,\"role\":\"other\"}]}",
    ] {
    assert_true(
      try {
        ignore(@model.ProcessSnapshot::decode(body))
        false
      } catch {
        _ => true
      },
    )
  }
}

///|
test "process snapshots bound row count and UTF-8 bytes independently" {
  let row : @model.ProcessObservation = {
    process: { pid: "1", parent: "0", state: "S", name: "init", rss_kib: None, },
    role: None,
  }
  let too_many : @model.ProcessSnapshot = {
    processes: Array::make(@model.PROCESS_LIMIT + 1, row),
  }
  let large = { ..row, process: { ..row.process, name: "路".repeat(64), }, }
  let too_large : @model.ProcessSnapshot = {
    processes: Array::make(@model.PROCESS_LIMIT, large),
  }
  for snapshot in [too_many, too_large] {
    try snapshot.encode() catch {
      _ => ()
    } noraise {
      _ => fail("oversized process snapshot")
    }
  }
}
