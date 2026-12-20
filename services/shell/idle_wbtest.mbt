///|
async test "idle input distinguishes data, EOF and timeout" {
  assert_eq(read_with_idle_timeout(() => Some(b"a"), 1000), Some(Some(b"a")))
  assert_eq(read_with_idle_timeout(() => None, 1000), Some(None))
  let mut cleaned = false
  let result = read_with_idle_timeout(
    () => {
      defer {
        cleaned = true
      }
      @async.sleep(1000)
      Some(b"late")
    },
    20,
  )
  assert_eq(result, None)
  assert_true(cleaned)
}

///|
async test "idle input does not turn an I/O failure into a timeout" {
  let failed = try {
    read_with_idle_timeout(() => fail("input failure"), 1000) |> ignore
    false
  } catch {
    _ => true
  }
  assert_true(failed)
}

///|
async test "an idle shell session returns after cancelling the pending read" {
  let mut cleaned = false
  let output : Array[String] = []
  @async.with_timeout(1000, () => {
    interact(
      read=() => {
        defer {
          cleaned = true
        }
        @async.sleep(1000)
        Some(b"late")
      },
      output=text => output.push(text),
      idle_ms=20,
    )
  })
  assert_true(cleaned)
  assert_eq(output, [
    "OpenLepus maintenance shell\n", "lepus> ", "\nSession timed out\n",
  ])
}

///|
async test "session rejects operators through the same output adapter" {
  let mut reads = 0
  let output : Array[String] = []
  interact(
    read=() => {
      reads += 1
      if reads == 1 {
        Some(b"x;z\n")
      } else {
        None
      }
    },
    output=text => output.push(text),
    idle_ms=1000,
  )
  assert_true(
    output.contains("Shell operators and quoting are not supported\n"),
  )
}

///|
async test "interactive dispatch uses the selected profile catalog" {
  for enabled in [false, true] {
    let complete : @async.Queue[Unit] = @async.Queue(kind=Blocking(1))
    let output : Array[String] = []
    let mut reads = 0
    let mut calls = 0
    interact(
      names=if enabled { ["devonly"] } else { [] },
      dispatch=(name, _) => {
        calls += 1
        if enabled && name == "devonly" {
          Some(0)
        } else {
          None
        }
      },
      read=() => {
        reads += 1
        if reads == 1 {
          Some(b"devonly\n")
        } else {
          complete.get()
          None
        }
      },
      output=text => {
        output.push(text)
        if calls > 0 && text.has_prefix("\r") {
          complete.put(())
        }
      },
      idle_ms=1000,
    )
    assert_eq(calls, 1)
    assert_eq(
      output.contains("Unsupported command or invalid arguments\n"),
      !enabled,
    )
  }
}
