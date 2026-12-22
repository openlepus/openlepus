///|
test "diagnostics use exact selectors and no caller-provided filesystem paths" {
  for source in @model.ProcSource::all() {
    assert_eq(
      @model.ProcSource::from_target(@model.PROC_PREFIX + source.key()),
      Some(source),
    )
    if source == Directory {
      assert_true(@model.ProcSource::file(source.path()) is None)
    } else {
      assert_eq(@model.ProcSource::file(source.path()), Some(source))
    }
  }
  for
    suffix in [
      "", "cmdline", "uptime/", "uptime?path=/etc/shadow", "/proc/stat", "../memory",
      "%2fproc%2fstat",
    ] {
    assert_true(
      @model.ProcSource::from_target(@model.PROC_PREFIX + suffix) is None,
    )
  }
  assert_eq(@model.last_lines("one\ntwo\nthree\n", 2), "two\nthree")
}

///|
test "kernel content and unavailable states remain distinct" {
  let cases : Array[@model.ProcReading] = [
    Content(""),
    Content("/proc"),
    Limited("entry"),
    Missing,
    Denied,
    Oversized,
    Unavailable,
  ]
  for reading in cases {
    let body = @json.to_json(reading).stringify()
    assert_eq(@model.ProcReading::decode(body), reading)
  }
}

///|
test "a kernel summary is separate from raw proc files and bounded by the window" {
  assert_true(
    @model.ProcSource::from_target(@model.PROC_PREFIX + @model.KERNEL_KEY)
    is None,
  )
  assert_true(@model.ProcSource::file("/proc/kmsg") is None)
  let valid : @model.KernelCounts = {
    levels: [1, 0, 0, 0, 0, 0, 0, 0],
    unknown: 0,
    link_up: 0,
    link_down: 0,
    oom: 0,
    io_errors: 0,
  }
  for
    counts in [
      { ..valid, levels: [], },
      { ..valid, unknown: -1, },
      { ..valid, unknown: 262144, },
      { ..valid, link_up: 2, },
      { ..valid, levels: Array::make(8, 0), },
    ] {
    let input = @json.to_json(@model.KernelSummary::Snapshot(counts)).stringify()
    assert_true(
      (Some(@model.KernelSummary::decode(input)) catch { _ => None }) is None,
    )
  }
}
