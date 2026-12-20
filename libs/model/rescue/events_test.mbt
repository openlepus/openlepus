///|
test "progress coalesces but an explicit media diagnosis is always published" {
  let writing : @rescue.Observation = {
    media: Blank,
    stage: Writing(percent=20),
  }
  assert_eq(writing.advance(Writing(percent=20), None), None)
  assert_eq(writing.advance(Writing(percent=20), Some(Blank)), Some(writing))
  assert_eq(
    writing.advance(Writing(percent=21), None),
    Some({ media: Blank, stage: Writing(percent=21), }),
  )
  let interrupted : @rescue.Observation = {
    media: Incomplete,
    stage: Interrupted,
  }
  assert_eq(writing.advance(Interrupted, Some(Incomplete)), Some(interrupted))
  assert_eq(
    interrupted.advance(Receiving, None),
    Some({ media: Incomplete, stage: Receiving, }),
  )
}

///|
test "the final response and public recovery stage agree for every installer result" {
  for action in [@rescue.Operation::Install, Repair] {
    let success = if action == Install { b"installed\n" } else { b"repaired\n" }
    let cases : Array[(Int32, @rescue.Stage, Bytes)] = [
      (0, Restarting, success),
      (2, Rejected, b"update_invalid\n"),
      (3, WrongDisk, b"wrong_disk\n"),
      (4, WrongDisk, b"wrong_disk\n"),
      (5, Failed, b"update_failed\n"),
      (-1, Failed, b"update_failed\n"),
      (1, Failed, b"update_failed\n"),
    ]
    for (code, stage, line) in cases {
      let result = action.completion(code)
      assert_eq(result.stage(), stage)
      assert_eq(result.line(), line)
      assert_eq(result.stage().busy(), code == 0)
    }
  }
}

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
