///|
test "each network editor has distinct controls and targets its own service" {
  let seen : Map[String, Bool] = Map([])
  for
    (form, kind) in [
      (@ui.wired_trial, @model.NetworkKind::Wired),
      (@ui.wireless_trial, @model.NetworkKind::Wireless),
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
      (Some(15), 15UL, @ui.TrialView::Pending(remaining=0UL), false, false),
      (
        Some(15),
        4294967296UL,
        @ui.TrialView::Pending(remaining=0UL),
        false,
        false,
      ),
    ] {
    let actual = @ui.trial_view(deadline, uptime)
    assert_eq(actual, view)
    assert_eq(actual.allows(Apply), apply)
    assert_eq(actual.allows(Confirm), confirm)
  }
}

///|
test "only the current controller can authorize a change or an unexpired trial" {
  let port : @model.PortStatus = { address: "192.0.2.2", rx: "0", tx: "0", }
  let radio : @model.WirelessStatus = {
    enabled: true,
    ssid: "lab",
    stations: [],
    deadline: 0,
    trial_id: None,
    notice: Quiet,
  }
  let active : @model.NetworkSample = {
    controller: Some(Current),
    storage: None,
    wan: port,
    lan: port,
    online: false,
    evidence: None,
    leases: [],
    dhcp: None,
    dns: None,
    settings: @model.Settings::initial(),
    deadline: 0,
    trial_id: None,
    wireless: Some(radio),
    health: None,
    traffic: None,
    wired_request: None,
    setup_lan: None,
    wireless_subnet: None,
    tf_operations: None,
    tf_build: None,
    boot_session: Some("12345678-1234-1234-1234-123456789abc"),
    uplink: None,
    wireless_request: None,
    slot: Some(System(A)),
    release: Some("lab"),
    trial: false,
  }
  fn actions(net : @model.NetworkSample, now : UInt64) -> @ui.Actions {
    @ui.actions(
      Some({
        network: Some(net),
        maintenance: Some(Idle),
        uptime_seconds: Some(now),
        memory: None,
        hostname: None,
      }),
    )
  }
  let ready = actions(active, 40UL)
  assert_true(ready.wired.allows(Apply) && ready.wireless.allows(Apply))
  assert_true(ready.install && ready.reset)
  assert_true(ready.restart is None)
  let installed = {
    ..active,
    storage: Some({ wired: Ready, wireless: Ready, }),
  }
  assert_eq(actions(installed, 40UL).restart, installed.boot_session)
  let tf = {
    ..installed,
    tf_operations: Some(true),
    slot: None,
    release: None,
  }
  let controls = actions(tf, 40UL)
  let labeled = { ..tf, tf_build: Some("dev-0123456789abcdef"), }
  assert_eq(actions(labeled, 40UL), controls)
  assert_eq(controls.restart, tf.boot_session)
  assert_true(controls.reset && !controls.install && !controls.accept)
  for
    partial in [
      { ..tf, tf_operations: None, },
      { ..labeled, tf_operations: None, },
      { ..installed, tf_operations: Some(true), },
      { ..tf, boot_session: Some(""), },
      { ..tf, release: Some("lab"), },
      { ..tf, boot_session: None, },
      { ..tf, controller: Some(Stale), },
    ] {
    let blocked = actions(partial, 40UL)
    assert_true(!blocked.reset && blocked.restart is None && !blocked.install)
  }
  let absent : @model.RadioObservation = {
    source: Inventory,
    state: Absent,
    at: 39UL,
    stations_known: false,
  }
  let evidence : @model.NetworkEvidence = {
    sampled_at: 40UL,
    radio: Some(absent),
    gateway_ping: None,
    internet: Unverified,
    wired_dhcp_epoch: None,
  }
  let no_radio = { ..installed, wireless: None, evidence: Some(evidence), }
  assert_true(actions(no_radio, 40UL).install)
  assert_false(actions(no_radio, 45UL).install)
  assert_false(actions({ ..no_radio, evidence: None, }, 40UL).install)
  assert_false(
    actions({ ..no_radio, wireless_request: Some(Apply), }, 40UL).install,
  )
  assert_false(actions({ ..no_radio, controller: Some(Stale), }, 40UL).install)
  for
    observation in [
      { ..absent, state: Unknown, },
      { ..absent, source: AccessPoint, },
      { ..absent, stations_known: true, },
      { ..absent, at: 41UL, },
    ] {
    assert_false(
      actions(
        {
          ..no_radio,
          evidence: Some({ ..evidence, radio: Some(observation), }),
        },
        40UL,
      ).install,
    )
  }
  for
    blocked in [
      { ..installed, slot: None, },
      { ..installed, boot_session: None, },
      { ..installed, controller: None, },
      { ..installed, controller: Some(Stale), },
      { ..installed, wired_request: Some(Apply), },
      { ..installed, wireless_request: Some(Confirm), },
      { ..installed, deadline: 42, },
      { ..installed, wireless: Some({ ..radio, deadline: 32, }), },
      { ..installed, wireless: None, },
      { ..installed, storage: Some({ wired: SyncPending, wireless: Ready, }), },
      { ..installed, trial: true, },
    ] {
    assert_true(actions(blocked, 40UL).restart is None)
  }
  assert_true(actions({ ..active, trial: true, }, 40UL).accept)
  let trials = {
    ..active,
    deadline: 50,
    trial_id: Some("wired"),
    wireless: Some({ ..radio, deadline: 45, trial_id: Some("radio"), }),
  }
  for loss in [None, Some(@model.ControllerState::Stale)] {
    let stopped = { ..active, controller: loss, }
    assert_eq(actions(stopped, 41UL), @ui.actions(None))
    assert_false(actions({ ..stopped, trial: true, }, 41UL).accept)
    let last = actions({ ..trials, controller: loss, }, 42UL)
    assert_eq(last.wired, Unverified(remaining=8UL))
    assert_eq(last.wireless, Unverified(remaining=3UL))
    assert_false(last.wired.allows(Confirm) || last.wireless.allows(Apply))
    let expired = actions({ ..trials, controller: loss, }, 51UL)
    assert_eq(expired.wireless, Unverified(remaining=0UL))
    assert_false(expired.wireless.allows(Confirm))
  }
  let restored = actions(trials, 45UL)
  // Missing or empty activation IDs cannot authorize a retry, even if
  // an older reader still sees a queued confirmation and a countdown.
  for id in [None, Some("")] {
    for queued in [None, Some(@model.TrialAction::Confirm)] {
      let missing = actions(
        {
          ..trials,
          trial_id: id,
          wireless: Some({ ..radio, deadline: 45, trial_id: id, }),
          wired_request: queued,
          wireless_request: queued,
        },
        41UL,
      )
      assert_eq(missing.wired, Unverified(remaining=9UL))
      assert_eq(missing.wireless, Unverified(remaining=4UL))
      assert_false(
        missing.wired.allows(Confirm) || missing.wireless.allows(Confirm),
      )
    }
  }
  assert_true(restored.wired.allows(Confirm))
  assert_false(restored.wireless.allows(Confirm))
  assert_eq(restored.wired, Pending(remaining=5UL))
  assert_eq(actions(active, 52UL), ready)
  for
    (wired, wireless) in [
      (@model.StorageState::WriteFailed, @model.StorageState::Ready),
      (Ready, WriteFailed),
      (WriteFailed, WriteFailed),
    ] {
    let failed = { ..trials, storage: Some({ wired, wireless, }), }
    for controller in [None, Some(@model.ControllerState::Stale)] {
      let read_only = actions({ ..failed, controller, }, 41UL)
      assert_false(read_only.wired.allows(Confirm))
      assert_false(read_only.wireless.allows(Confirm))
      assert_eq(read_only.wired, Unverified(remaining=9UL))
      assert_eq(read_only.wireless, Unverified(remaining=4UL))
    }
    let retry = actions(failed, 41UL)
    assert_eq(retry.wired.allows(Confirm), wireless == Ready)
    assert_eq(retry.wireless.allows(Confirm), wired == Ready)
    assert_false(actions(failed, 50UL).wired.allows(Confirm))
    assert_false(actions(failed, 45UL).wireless.allows(Confirm))
  }
  let blocked = {
    ..active,
    storage: Some({ wired: Ready, wireless: RestoreFailed, }),
  }
  assert_eq(actions(blocked, 41UL), @ui.actions(None))
  assert_false(actions({ ..blocked, trial: true, }, 41UL).accept)
  let syncing = {
    ..trials,
    storage: Some({ wired: SyncPending, wireless: Ready, }),
  }
  assert_false(actions(syncing, 41UL).wired.allows(Confirm))
  assert_false(actions(syncing, 41UL).wireless.allows(Confirm))
  assert_eq(actions(syncing, 51UL).wired, Unverified(remaining=0UL))
}

///|
test "both locales distinguish saving, recovering and restored settings" {
  for lang in [@ui.En, ZhCN] {
    assert_eq(@ui.Message::StorageUnavailable.code(), "storage_unavailable")
    assert_false(lang.text(StorageUnavailable).is_empty())
    for kind in [@model.NetworkKind::Wired, Wireless] {
      assert_eq(lang.text(Storage(kind, Ready)), "")
      let seen : Map[String, Bool] = Map([])
      for
        state in [
          @model.StorageState::WriteFailed,
          SyncPending,
          RestoreFailed,
          Restored,
          Unknown,
        ] {
        let text = lang.text(Storage(kind, state))
        assert_false(text.is_empty() || seen.contains(text))
        seen[text] = true
      }
    }
  }
}

///|
test "a composed page subscribes only to the union of its components" {
  assert_eq(@ui.page_topics([Interface(Lan)]), [Network])
  assert_eq(@ui.page_topics([Throughput]), [Network])
  assert_eq(@ui.page_topics([Interface(Wan)]), [Network, Uptime])
  assert_eq(@ui.page_topics([Radio]), [Network, Uptime])
  assert_eq(@ui.page_topics([Diagnostics]), [Network, Uptime])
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
