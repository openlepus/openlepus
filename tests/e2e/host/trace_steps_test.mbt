///|
async test "only the selected detail is printed, with the same result and error" {
  assert_eq(subject("level", []), "error")
  guard subject("level", ["verbose"]) is { "error": String(msg), .. } else {
    fail("accepted verbose")
  }
  assert_true(msg.contains("OPENLEPUS_TEST_LOG"))
  for level in ["off", "error", "info", "debug"] {
    let l = s(level)
    assert_eq(subject("steps", [l, "private", [], "ok"]), [42, []])
    guard subject("steps", [l, "firmware", [["mark", "update-http", 202]], "ok"])
      is [42, Array(logs)] else {
      fail("lost result")
    }
    assert_eq(logs.length(), if level is ("info" | "debug") { 1 } else { 0 })
    assert_eq(
      Json::array(logs).stringify().contains("update-http=202"),
      level == "debug",
    )
    let events : Array[Json] = [
      ["mark", "Authorization: private"],
      ["mark", ["private"]],
      ["mark", "update-http", 0, 1, 2, 3],
    ]
    for i in 0..<50 {
      events.push(["mark", "update-http", num(i)])
    }
    events.push(["mark", "write-start", "private"])
    let failed = subject("steps", [l, "firmware", Json::array(events), "fail"])
    let cancelled = subject("steps", [
      l,
      "firmware",
      [["mark", "trial-expired"]],
      "cancel",
    ])
    if level == "off" {
      assert_eq(failed, [true, []])
      assert_eq(cancelled, [true, []])
    } else {
      guard failed is [true, [String(log)]] &&
        cancelled is [true, [String(stop)]] else {
        fail("lost failure or diagnostic")
      }
      ordered(log, [
        "failed ", "dropped=27 ", "update-http=49 ", "write-start=?",
      ])
      for secret in ["private", "Authorization", "update-http=0"] {
        assert_false(log.contains(secret))
      }
      ordered(stop, ["cancelled ", "trial-expired"])
    }
  }
}

///|
async test "a complete upload keeps the device and browser milestones in the failure trace" {
  let url = s("https://private.invalid/api/v1/update")
  let events : Array[Json] = [
    ["request", url, 202],
    ["line", "private"],
    ["line", "update: first block durable"],
  ]
  for i in 0..<=20 {
    events.push([
      "frame",
      { "type": "progress", "stage": ["Writing", { "percent": num(i * 5) }] },
    ])
  }
  events.push(["response", url, 202])
  events.push(["line", "OpenLepus EFI: start slot A trial=1"])
  guard subject("steps", ["error", "firmware", Json::array(events), "fail"])
    is [true, [String(log)]] else {
    fail("lost upload failure")
  }
  ordered(log, [
    "update-request ", "first-block-durable ", "write-frame=100 ", "update-http=202 ",
    "slot-a",
  ])
  assert_false(log.contains("private"))
}
