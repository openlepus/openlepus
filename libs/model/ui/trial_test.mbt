///|
test "each network editor has distinct controls and targets its own service" {
  let seen : Map[String, Bool] = Map([])
  for
    (form, kind) in [
      (@ui.wired_trial, @model.Wired),
      (@ui.wireless_trial, @model.Wireless),
    ] {
    for
      id in [
        form.apply,
        form.confirm,
        form.result,
        Toggle(form.editor),
        Panel(form.editor),
      ] {
      assert_false(seen.contains(id.id()))
      seen[id.id()] = true
    }
    for lang in [@ui.ZhCN, @ui.En] {
      assert_false(lang.text(form.apply_label).is_empty())
      assert_false(lang.text(form.toggle_label).is_empty())
    }
    assert_eq(form.action(Apply), Configure(kind, Apply))
    assert_eq(form.action(Confirm), Configure(kind, Confirm))
  }
}

///|
test "only the device can leave the trial phase" {
  for
    (deadline, uptime, view, apply, confirm) in [
      (None, 10UL, @ui.TrialView::Waiting, false, false),
      (Some(-1), 10UL, @ui.TrialView::Waiting, false, false),
      (Some(0), 10UL, @ui.TrialView::Editable, true, false),
      (Some(15), 10UL, @ui.TrialView::Pending(remaining=5UL), false, true),
      (Some(15), 15UL, @ui.TrialView::Pending(remaining=0UL), false, true),
      (
        Some(15),
        4294967296UL,
        @ui.TrialView::Pending(remaining=0UL),
        false,
        true,
      ),
    ] {
    let actual = @ui.trial_view(deadline, uptime)
    assert_eq(actual, view)
    assert_eq(actual.allows(Apply), apply)
    assert_eq(actual.allows(Confirm), confirm)
  }
}

///|
test "a composed page subscribes only to the union of its components" {
  assert_eq(@ui.page_topics([Interface(Lan)]), [Network])
  assert_eq(@ui.page_topics([Throughput, Interface(Wan)]), [Network])
  assert_eq(@ui.page_topics([Memory]), [Memory])
  assert_eq(@ui.page_topics([Clients, Interface(Wan)]), [Network, Uptime])
  assert_eq(@ui.page_topics([Settings(Wireless), Settings(System)]), [
    Network,
    Uptime,
    Maintenance,
  ])
  assert_eq(@ui.page_topics([Device, Trend, Memory]), [Hostname, Uptime, Memory])
  assert_eq(@ui.page_topics([]), [Uptime])
}

///|
test "both locales explain all public maintenance and rescue stages" {
  for lang in [@ui.En, ZhCN] {
    for
      stage in [
        @model.Maintenance::Receiving,
        Writing(percent=25),
        Verifying,
        Confirming,
        Resetting,
        Restarting,
      ] {
      assert_false(lang.maintenance_text(stage).is_empty())
    }
    assert_eq(lang.maintenance_text(Idle), "")
    assert_eq(lang.stage_text(Some(Idle)), "")
    assert_false(lang.stage_text(None).is_empty())
    for
      stage in [
        @rescue.Stage::Checking,
        Receiving,
        Writing(percent=25),
        Verifying,
        Activating,
        Restarting,
        Interrupted,
        Rejected,
        WrongDisk,
        Failed,
      ] {
      assert_false(lang.stage_text(Some(stage)).is_empty())
    }
    assert_true(lang.stage_text(Some(Writing(percent=25))).contains("25%"))
  }
}
