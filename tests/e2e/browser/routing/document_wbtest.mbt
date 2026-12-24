///|
async test "navigation retains only a replacement document subscription" {
  for replacement in [false, true] {
    fn feed(id : String) -> Feed {
      {
        id,
        history: false,
        closed: false,
        frames: [
          @js.from_entries([
            ("type", @js.any("snapshot")),
            ("data", @js.any(id)),
          ]),
        ],
      }
    }
    let reader : Reader = {
      current: Some(feed("100/1")),
      private_field: false,
      trace: [],
    }
    let mut notify : ((Bool) -> Unit)? = None
    let selected = feed("200/1")
    let result = reader.navigate(
      false,
      callback => {
        notify = Some(callback)
        () => notify = None
      },
      () => {
        reader.current = Some(
          if replacement {
            selected
          } else {
            feed("100/2")
          },
        )
        notify.unwrap()(true)
        if replacement {
          assert_true(
            reader.current is Some(current) && physical_equal(current, selected),
          )
        } else {
          assert_true(reader.current is None)
          reader.current = Some(selected)
        }
      },
      () => (),
    )
    assert_true(physical_equal(result.feed, selected))
  }
}
