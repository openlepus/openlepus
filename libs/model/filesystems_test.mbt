///|
test "filesystem observations preserve zero and omitted volumes across JSON" {
  let sample : @model.Filesystems = {
    root: Some({ total_bytes: 0UL, free_bytes: 0UL, available_bytes: 0UL, }),
    state: Some({
      total_bytes: 9007199254740993UL,
      free_bytes: 12UL,
      available_bytes: 7UL,
    }),
    data: None,
  }
  let encoded = @json.to_json(sample).stringify()
  assert_false(encoded.contains("\"data\""))
  assert_eq(@model.Filesystems::decode(encoded), sample)
  for
    row in [
      @model.FilesystemSpace::{
        total_bytes: 10UL,
        free_bytes: 12UL,
        available_bytes: 7UL,
      },
      @model.FilesystemSpace::{
        total_bytes: 10UL,
        free_bytes: 5UL,
        available_bytes: 7UL,
      },
    ] {
    let invalid = { ..sample, state: Some(row), }
    try @model.Filesystems::decode(@json.to_json(invalid).stringify()) catch {
      _ => ()
    } noraise {
      _ => fail("accepted inconsistent counters")
    }
  }
}
