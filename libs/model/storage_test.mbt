///|
test "storage states have stable wire names and unknown codes fail closed" {
  for
    (status, code) in [
      (@model.StorageState::Ready, "ready"),
      (WriteFailed, "write_failed"),
      (SyncPending, "sync_pending"),
      (RestoreFailed, "restore_failed"),
      (Restored, "restored"),
      (Unknown, "unknown"),
    ] {
    assert_eq(status.code(), code)
    assert_eq(@json.ToJson::to_json(status), Json::string(code))
    let parsed : @model.StorageState = @json.from_json(Json::string(code))
    assert_eq(parsed, status)
  }
  let unknown : @model.StorageState = @json.from_json(
    Json::string("new_status"),
  )
  assert_eq(unknown, Unknown)
}

///|
test "storage blocks competing changes while allowing only a failed pre-replacement retry" {
  let healthy : @model.StorageStatus = { wired: Ready, wireless: Restored, }
  assert_true(healthy.allows(None))
  for
    state in [
      @model.StorageState::WriteFailed,
      SyncPending,
      RestoreFailed,
      Unknown,
    ] {
    let wired = { ..healthy, wired: state, }
    let wireless = { ..healthy, wireless: state, }
    assert_false(wired.allows(None) || wireless.allows(None))
    assert_false(wired.allows(Some(Wireless)))
    assert_false(wireless.allows(Some(Wired)))
    assert_eq(wired.allows(Some(Wired)), state == WriteFailed)
    assert_eq(wireless.allows(Some(Wireless)), state == WriteFailed)
  }
}
