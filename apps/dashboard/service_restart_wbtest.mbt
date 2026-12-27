///|
test "only reviewed services can be selected while the feed is current" {
  let controls = restart_controls()
  fn enabled(phase : RestartPhase, ready : Bool) -> Array[@ui.Element] {
    controls.filter(f => (f.select)({ ready, phase, })).map(f => f.id)
  }
  let loaded = RestartPhase::Loaded({
    snapshot: Some({
      owner: "test",
      lan_dns: Some(1UL),
      lan_dhcp: None,
      https: None,
      ntp: Some(3UL),
    }),
    network: None,
    manager: None,
  })
  assert_true(enabled(Idle, true) == [ServiceRestartRefresh])
  assert_true(
    enabled(Loaded({ snapshot: None, manager: None, network: None, }), true) ==
    [ServiceRestartRefresh],
  )
  assert_true(
    enabled(loaded, true) ==
    [ServiceRestartRefresh, ServiceRestartNtp, ServiceRestartDns],
  )
  assert_true(enabled(loaded, false).is_empty())
  assert_true(enabled(Loading, true).is_empty())
  assert_true(enabled(Submitting, true).is_empty())
}
