///|
test "the default and selectable history windows fit fifteen minutes" {
  assert_eq(@ui.trend_windows_seconds(), [60, 300, 900])
}

///|
test "only failing and unobserved services need attention" {
  assert_eq(@ui.En.service_notices(None), "")
  assert_eq(
    @ui.ZhCN.service_notices(
      Some([
        { service: ManagementProxy, condition: Ready, repairs: 1UL, },
        { service: AccessPoint, condition: Unknown, repairs: 0UL, },
        { service: Forwarding, condition: Drifted, repairs: 0UL, },
      ]),
    ),
    "暂时无法确认无线接入点的状态。\nIPv4 转发 尚未恢复，设备将自动重试。",
  )
}
