///|
async test "only the selected detail is printed, with the same result and error" {
  assert_eq(@shared.log_level("error"), "error")
  assert_eq(@shared.log_level("verbose"), "")
  for level in ["off", "error", "info", "debug"] {
    let l = s(level)
    assert_eq(exercise([l, "private", [], "ok"]), [42, []])
    guard exercise([l, "firmware", [["mark", "update-http", 202]], "ok"])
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
    let failed = exercise([l, "firmware", Json::array(events), "fail"])
    let cancelled = exercise([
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
  guard exercise(["error", "firmware", Json::array(events), "fail"])
    is [true, [String(log)]] else {
    fail("lost upload failure")
  }
  ordered(log, [
    "update-request ", "first-block-durable ", "write-frame=100 ", "update-http=202 ",
    "slot-a",
  ])
  assert_false(log.contains("private"))
}

///|
suberror FailedStep {
  FailedStep(Ref[Int32])
}

///|
fn exercise(input : Json) -> Json raise {
  guard input is [String(level), String(area), Array(events), String(outcome)] else {
    fail("invalid steps")
  }
  let t = @shared.new_steps(level, area)
  let progress = @shared.new_progress()
  let logs = []
  let token = Ref(1)
  fn finish(state : String) -> Unit {
    let line = @shared.finish_steps(t, 100, state)
    if line != "" {
      logs.push(s(line))
    }
  }
  fn invoke() -> Int32 raise {
    errdefer finish("failed")
    for i, event in events {
      match event {
        ["mark", String(label), .. args] =>
          @shared.mark(t, i, label, args.to_owned())
        ["mark", ..] => ()
        ["line", String(line)] =>
          @shared.mark(t, i, @shared.slot_line(line), [])
        ["frame", frame] => {
          let result = @shared.slot_frame(progress, frame.stringify())
          if result.split_once("=") is Some((label, n)) {
            @shared.mark(t, i, label.to_owned(), [@json.parse(n)])
          }
        }
        [String(kind), String(url), status] =>
          @shared.mark(
            t,
            i,
            @shared.slot_http(kind, url),
            if kind == "response" {
              [status]
            } else {
              []
            },
          )
        _ => fail("unknown step")
      }
    }
    if outcome == "cancel" {
      finish("cancelled")
    }
    if outcome != "ok" {
      raise FailedStep(token)
    }
    finish("ok")
    42
  }
  let result = num(invoke()) catch {
    FailedStep(original) => {
      original.val = 2
      Json::boolean(token.val == 2)
    }
    e => raise e
  }
  [result, Json::array(logs)]
}
