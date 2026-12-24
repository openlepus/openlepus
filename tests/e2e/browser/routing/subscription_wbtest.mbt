///|
async test "a reconnect during reload cannot supply the next document's snapshot" {
  @async.with_timeout(2000, () => {
    for history in [false, true] {
      let reader : Reader = { current: None, private_field: false, trace: [], }
      let mut fresh = false
      let mut notify : ((Bool) -> Unit)? = None
      fn frame(id : String, include_history : Bool) -> Feed {
        {
          id,
          history: include_history,
          closed: false,
          frames: [
            @js.from_entries([
              ("type", @js.any("snapshot")),
              ("data", @js.from_entries([("id", @js.any(id))])),
            ]),
          ],
        }
      }
      let selected = frame(if history { "4" } else { "3" }, history)
      @async.with_task_group(group => {
        let result = reader.navigate(
          history,
          fn(callback) {
            notify = Some(callback)
            () => notify = None
          },
          () => {
            reader.current = Some(frame("1", history))
            notify.unwrap()(false)
            assert_true(reader.current is Some(_))
            reader.current = Some(frame("2", history))
            notify.unwrap()(true)
            assert_true(reader.current is None)
            if history {
              reader.current = Some(frame("3", false))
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
