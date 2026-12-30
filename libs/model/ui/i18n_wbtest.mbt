///|
test "language preferences are request-local" {
  assert_eq(negotiate("en-GB, zh;q=0.1"), En)
  assert_eq(negotiate("zh-CN; q=0.2, EN-US;q=0.9"), En)
  assert_eq(negotiate("zh-Hans, en"), ZhCN)
  assert_eq(negotiate("en;q=0, de"), ZhCN)
  assert_eq(negotiate("en;q=bogus"), ZhCN)
  assert_eq(negotiate("fr-FR"), ZhCN)
  assert_eq(negotiate("zh", cookie="a=b; openlepus_lang=en"), En)
  assert_eq(negotiate("en", cookie="openlepus_lang=zh-CN"), ZhCN)
  assert_eq(negotiate("en", cookie="openlepus_lang=invalid"), En)
  assert_eq(negotiate(""), ZhCN)
}

///|
test "typed messages preserve literal values, external codes and both languages" {
  let switching = Message::Switching(address="{seconds}", seconds="30")
  assert_eq(switching.code(), "switching")
  assert_eq(switching.params(), { "address": "{seconds}", "seconds": "30" })
  assert_eq(
    Locale::En.text(switching),
    "Switching to {seconds}. Confirm within 30 seconds.",
  )
  assert_eq(
    Locale::ZhCN.text(Switching(address="10.42.0.1", seconds="30")),
    "正在切换至 10.42.0.1，请在 30 秒内确认",
  )
  for
    (problem, code) in [
      (@model.SettingsProblem::WanRange, "wan_range"),
      (WanPrefix, "wan_prefix"),
      (WanGateway, "wan_gateway"),
      (LanRange, "lan_range"),
      (LanPrefix, "lan_prefix"),
      (NetworkOverlap, "network_overlap"),
      (ResolverInvalid, "resolver_invalid"),
      (PoolSubnet, "pool_subnet"),
      (PoolOrder, "pool_order"),
      (PoolConflict, "pool_conflict"),
      (ReservationInvalid, "reservation_invalid"),
      (ReservationDuplicate, "reservation_duplicate"),
      (ReservationLimit, "reservation_limit"),
      (ReservationUnavailable, "reservation_unavailable"),
      (ReservationConflict, "reservation_conflict"),
      (SsidInvalid, "ssid_invalid"),
      (PasswordInvalid, "password_invalid"),
    ] {
    let key = Message::Problem(problem)
    assert_eq(key.code(), code)
    assert_true(key.params().is_empty())
    assert_false(Locale::En.text(key).is_empty())
    assert_false(Locale::ZhCN.text(key).is_empty())
  }
  assert_eq(Locale::En.text(Notice(Quiet)), "")
  assert_eq(Locale::En.text(Notice(Unknown)), Locale::En.text(WifiUnknown))
}

///|
test "setup guidance and factory reset have complete translations" {
  for lang in [Locale::ZhCN, En] {
    assert_true(lang.text(ResetInfo).contains(@model.Settings::initial().lan))
  }
  for
    message in [
      Message::Setup,
      SetupEdit,
      SetupGuide,
      SetupReview,
      SetupReconnect,
      SetupRelay,
      SetupFallback,
      ResetInfo,
      Diagnostics,
      WanAlert,
      DnsAlert,
      ServiceAlert,
      StorageAlert,
      LocalDns,
      UpstreamDns,
      CheckResult(Unknown),
      CheckConnection,
      CheckResolver,
      CheckService,
      CheckStorage,
      RescueGuide,
      RestartAction,
      RestartInfo,
      ConfirmRestart,
      RestartInvalid,
      RestartSubmitting,
      RestartWaiting,
      RestartUnconfirmed,
      RestartObserved,
      NewBoot,
      RestartUnknown,
    ] {
    let (zh, en) = message.entry().1
    assert_false(zh.is_empty() || en.is_empty() || zh == en)
  }
}

///|
test "recovery diagnostics and transfer stages have distinct translations" {
  for
    media in [
      @rescue.Media::Missing,
      Unverified,
      Blank,
      Incomplete,
      Unsupported,
      Damaged,
      Recognized,
      Unreadable,
      Multiple,
    ] {
    assert_false(Locale::En.media_text(media) == Locale::ZhCN.media_text(media))
  }
  for lang in [Locale::En, ZhCN] {
    assert_false(
      lang.transfer_text(Repaired) == lang.transfer_text(Repaired, compact=true),
    )
    assert_eq(
      lang.transfer_text(Failed),
      lang.transfer_text(Failed, compact=true),
    )
  }
  for
    stage in [
      @rescue.Transfer::Sending,
      Waiting,
      Verifying,
      Writing,
      Installed,
      Repaired,
      Restarting,
      Denied,
      Invalid,
      WrongDisk,
      Failed,
      Interrupted,
    ] {
    assert_false(
      Locale::En.transfer_text(stage) == Locale::ZhCN.transfer_text(stage),
    )
  }
}
