///|
async test "a reconnect during reload cannot supply the next document's snapshot" {
  @async.with_timeout(2000, () => {
    for history in [false, true] {
      let reader : Reader = { current: None, private_field: false, trace: [], }
      let mut fresh = false
      let mut notify : ((Bool) -> Unit)? = None
      let selected = snapshot_feed(
        if history {
          "new/2"
        } else {
          "new/1"
        },
        history,
      )
      @async.with_task_group(group => {
        let result = reader.navigate(
          history,
          fn(callback) {
            notify = Some(callback)
            () => notify = None
          },
          () => {
            reader.current = Some(snapshot_feed("1", history))
            notify.unwrap()(false)
            assert_true(reader.current is Some(_))
            reader.current = Some(snapshot_feed("2", history))
            notify.unwrap()(true)
            assert_true(reader.current is None)
            if history {
              reader.current = Some(snapshot_feed("new/1", false))
              group.spawn_bg(() => {
                @async.sleep(10)
                reader.current = Some(selected)
              })
            } else {
              reader.current = Some(selected)
            }
          },
          () => fresh = true,
        )
        assert_true(
          fresh && notify is None && physical_equal(result.feed, selected),
        )
        assert_eq(result.data["id"].to_string(), selected.id)
      })
    }
  })
}

///|
fn snapshot_feed(id : String, history : Bool) -> Feed {
  {
    id,
    history,
    closed: false,
    frames: [
      @js.from_entries([
        ("type", @js.any("snapshot")),
        ("data", @js.from_entries([("id", @js.any(id))])),
      ]),
    ],
  }
}

///|
async test "reload follows a reconnect after the first stream closes without a snapshot" {
  @async.with_timeout(2000, () => {
    for history in [false, true] {
      let previous = snapshot_feed("old/1", history)
      let reader : Reader = {
        current: Some(previous),
        private_field: false,
        trace: [],
      }
      let first = snapshot_feed("new/1", history)
      first.frames.clear()
      let selected = snapshot_feed("new/2", history)
      let mut notify : ((Bool) -> Unit)? = None
      let mut fresh_calls = 0
      @async.with_task_group(group => {
        let result = reader.navigate(
          history,
          callback => {
            notify = Some(callback)
            () => notify = None
          },
          () => {
            notify.unwrap()(true)
            reader.current = Some(first)
            group.spawn_bg(() => {
              @async.sleep(20)
              first.closed = true
              @async.sleep(20)
              // A late old-document snapshot cannot satisfy recovery.
              reader.current = Some(snapshot_feed("old/2", history))
              @async.sleep(20)
              reader.current = Some(selected)
            })
          },
          () => fresh_calls += 1,
        )
        assert_true(physical_equal(result.feed, selected))
        assert_eq(result.data["id"].to_string(), selected.id)
        assert_eq(fresh_calls, 1)
        assert_true(notify is None)
      })
    }
  })
}

///|
async test "a feed retired while checking page readiness cannot supply the result" {
  @async.with_timeout(2000, () => {
    let reader : Reader = { current: None, private_field: false, trace: [], }
    let first = snapshot_feed("new/1", false)
    let selected = snapshot_feed("new/2", false)
    let mut notify : ((Bool) -> Unit)? = None
    let mut fresh_calls = 0
    let result = reader.navigate(
      false,
      callback => {
        notify = Some(callback)
        () => notify = None
      },
      () => {
        notify.unwrap()(true)
        reader.current = Some(first)
      },
      () => {
        fresh_calls += 1
        if fresh_calls == 1 {
          first.closed = true
          reader.current = Some(selected)
        }
      },
    )
    assert_true(physical_equal(result.feed, selected))
    assert_eq(result.data["id"].to_string(), selected.id)
    assert_eq(fresh_calls, 2)
    assert_true(notify is None)
  })
}

///|
async test "a new document observed before navigation notification is preserved" {
  let reader : Reader = {
    current: Some(snapshot_feed("old/1", false)),
    private_field: false,
    trace: [],
  }
  let selected = snapshot_feed("new/1", false)
  let mut notify : ((Bool) -> Unit)? = None
  let result = reader.navigate(
    false,
    callback => {
      notify = Some(callback)
      () => notify = None
    },
    () => {
      reader.current = Some(selected)
      notify.unwrap()(true)
    },
    () => (),
  )
  assert_true(physical_equal(result.feed, selected))
  assert_true(notify is None)
}

///|
async test "reconnecting without a snapshot cannot reset the navigation deadline" {
  @async.with_timeout(2000, () => {
    let reader : Reader = { current: None, private_field: false, trace: [], }
    let mut notify : ((Bool) -> Unit)? = None
    @async.with_task_group(group => {
      let error = @test.expect_error_async(() => {
        reader.navigate(
          false,
          callback => {
            notify = Some(callback)
            () => notify = None
          },
          () => {
            notify.unwrap()(true)
            group.spawn_bg(no_wait=true, () => {
              for i in 0..<100 {
                let next = snapshot_feed("new/" + i.to_string(), false)
                next.frames.clear()
                if reader.current is Some(previous) {
                  previous.closed = true
                }
                reader.current = Some(next)
                @async.sleep(10)
              }
            })
          },
          () => fail("no snapshot was received"),
          timeout=50,
        )
        |> ignore
      })
      assert_true(error is @async.TimeoutError)
      assert_true(notify is None)
    })
  })
}

///|
test "routing observations skip empty frames before a network update" {
  for text in ["{}", "{\"data\":null}", "{\"data\":{}}"] {
    assert_true(@js.is_undefined(frame_network(@js.json_parse(text))))
  }
  let update = @js.json_parse(
    "{\"data\":{\"network.status\":{\"deadline\":0}}}",
  )
  assert_eq(frame_network(update)["deadline"].to_string(), "0")
}

///|
test "wireless failure diagnostics distinguish an ended trial from a missing trial" {
  let frames = [
    @js.json_parse("{}"),
    @js.json_parse(
      (
        #|{"revision":"4","data":{"network.status":{"wireless_request":"Apply"}}}
      ),
    ),
  ]
  assert_eq(
    wireless_trace(frames),
    "revision=4 apply=true trial=false ended=false target=unknown station=unknown",
  )
  frames.push(
    @js.json_parse(
      (
        #|{"revision":"5","data":{"network.status":{"wireless":{"deadline":44,"trial_id":"private","ssid":"private","stations":[]}}}}
      ),
    ),
  )
  assert_eq(
    wireless_trace(frames),
    "revision=5 apply=true trial=true ended=false target=false station=false",
  )
  frames.push(
    @js.json_parse(
      (
        #|{"revision":"6","data":{"network.status":{"wireless":{"deadline":0,"ssid":"客厅-Lab","stations":["private"]}}}}
      ),
    ),
  )
  assert_eq(
    wireless_trace(frames),
    "revision=6 apply=true trial=true ended=true target=true station=true",
  )
}
