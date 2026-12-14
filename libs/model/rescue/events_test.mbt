///|
test "recovery events encode complete bounded observations for both profiles" {
  let stages : Array[@rescue.Stage] = [
    Idle,
    Checking,
    Receiving,
    Writing(percent=0),
    Writing(percent=55),
    Writing(percent=100),
    Verifying,
    Activating,
    Restarting,
    Interrupted,
    Rejected,
    WrongDisk,
    Failed,
  ]
  for media in @rescue.Media::all() {
    for stage in stages {
      let state : @rescue.Observation = { media, stage, }
      let data = state.encode()
      assert_eq(@rescue.Observation::parse(data), Some(state))
      assert_true(("data: " + data + "\n\n").length() <= 96)
      assert_true(data.iter().all(c => c >= ' ' && c <= '~'))
    }
  }
  for
    invalid in [
      "blank", "blank ", "disk idle", "blank writing", "blank writing -1", "blank writing 101",
      "blank writing 1.5", "blank idle 1", "unsupported writing 20\n", "blank unknown",
    ] {
    assert_eq(@rescue.Observation::parse(invalid), None)
  }
}

///|
test "only finished or interrupted recovery observations allow another action" {
  for
    stage in [
      @rescue.Stage::Checking,
      Receiving,
      Writing(percent=100),
      Verifying,
      Activating,
      Restarting,
    ] {
    assert_true(stage.busy())
  }
  for stage in [@rescue.Stage::Idle, Failed, Interrupted, WrongDisk, Rejected] {
    assert_false(stage.busy())
  }
}
