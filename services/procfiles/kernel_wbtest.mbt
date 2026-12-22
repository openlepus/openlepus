///|
test "only aggregate counts survive malformed and sensitive kernel lines" {
  let sample = b"<6>[ 1.2] private-id Link is Up\n<4>port Link is Down\n<3>I/O error, dev secret\n<2>Out of memory: Killed process 123\n<191>secret\n<192>bad\n<>bad\ncontinuation\xff\n\n<0>panic"
  let reading = summarize(sample, sample.length())
  assert_eq(
    reading,
    @model.KernelSummary::Snapshot({
      levels: [1, 0, 1, 1, 1, 0, 1, 1],
      unknown: 3,
      link_up: 1,
      link_down: 1,
      oom: 1,
      io_errors: 1,
    }),
  )
  let encoded = @json.to_json(reading).stringify()
  assert_eq(@model.KernelSummary::decode(encoded), reading)
  for
    word in [
      "private-id", "secret", "port", "123", "Link is", "panic", "bad", "continuation",
    ] {
    assert_false(encoded.contains(word))
  }
}

///|
test "kernel snapshots distinguish empty denied unavailable and bounded reads" {
  assert_eq(summarize(b"", 0), @model.KernelSummary::Empty)
  for code in [-1, -13] {
    assert_eq(summarize(b"", code), @model.KernelSummary::Denied)
  }
  for code in [-38, -5, 1, 262145] {
    assert_eq(summarize(b"", code), @model.KernelSummary::Unavailable)
  }
  let data = b"<5>ok\n<1>Link is Down"
  assert_eq(
    summarize(data, 6),
    @model.KernelSummary::Snapshot({
      levels: [0, 0, 0, 0, 0, 1, 0, 0],
      unknown: 0,
      link_up: 0,
      link_down: 0,
      oom: 0,
      io_errors: 0,
    }),
  )
  let full = Bytes::make(WINDOW, b'x')
  assert_eq(
    summarize(full, WINDOW),
    @model.KernelSummary::Snapshot({
      levels: [0, 0, 0, 0, 0, 0, 0, 0],
      unknown: 1,
      link_up: 0,
      link_down: 0,
      oom: 0,
      io_errors: 0,
    }),
  )
}
