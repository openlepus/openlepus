///|
test "wireless names are byte bounded and password changes remain write-only" {
  let cfg : @model.WirelessSettings = {
    enabled: true,
    ssid: "客厅",
    password: "",
  }
  assert_eq(cfg.problem(), None)
  assert_eq(@model.WirelessSettings::decode(cfg.encode()).ssid, cfg.ssid)
  for name in [" ", "foo\nbar", "月月月月月月月月月月月"] {
    let next = { ..cfg, ssid: name, }
    assert_true(next.problem() is Some(_))
  }
  for p in ["short", "invalid\nline", "quoted\"text", "abc\\defg"] {
    let next = { ..cfg, password: p, }
    assert_true(next.problem() is Some(_))
  }
  let status : @model.WirelessStatus = {
    ssid: cfg.ssid,
    enabled: true,
    stations: [],
    deadline: 0,
    trial_id: None,
    notice: Quiet,
  }
  assert_false(status.encode().contains("password"))
  assert_eq(@model.WirelessStatus::decode(status.encode()), status)
  for
    (notice, code) in [
      (@model.WirelessNotice::Quiet, ""),
      (Unready, "wifi_unready"),
      (Restored, "wifi_restored"),
      (Saved, "wifi_saved"),
      (Reverted, "wifi_reverted"),
    ] {
    let value = { ..status, notice, }
    assert_eq(@model.WirelessStatus::decode(value.encode()), value)
    assert_eq(@json.ToJson::to_json(notice), Json::string(code))
  }
  let future : @model.WirelessNotice = @json.from_json("wifi_future")
  assert_eq(future, Unknown)
}
