///|
test "the default and selectable history windows fit fifteen minutes" {
  assert_eq(@ui.trend_windows_seconds(), [60, 300, 900])
}

///|
test "only failing and unobserved services need attention" {
  assert_eq(@ui.En.service_notices(None, sampled_at=10UL, uptime=10UL), "")
  assert_eq(
    @ui.ZhCN.service_notices(
      Some([
        {
          service: ManagementProxy,
          condition: Ready,
          at: Some(10UL),
          repairs: 1UL,
        },
        {
          service: AccessPoint,
          condition: Unknown,
          at: Some(10UL),
          repairs: 0UL,
        },
        {
          service: Forwarding,
          condition: Drifted,
          at: Some(10UL),
          repairs: 0UL,
        },
      ]),
      sampled_at=10UL,
      uptime=10UL,
    ),
    "暂时无法确认无线接入点的状态。\nIPv4 转发 尚未恢复，设备将自动重试。",
  )
}

///|
test "DNS checks age independently of the controller and forwarding" {
  let lan : @model.ServiceStatus = {
    service: LanDhcpDns,
    at: Some(100UL),
    condition: TimedOut,
    repairs: 0UL,
  }
  let radio = { ..lan, service: WirelessDhcpDns, }
  let forwarding = { ..lan, service: Forwarding, condition: Ready, }
  let checks = Some([lan, radio, forwarding])
  assert_eq(
    @ui.En.service_notices(checks, sampled_at=105UL, uptime=104UL),
    "The wired DNS check timed out.\nThe wireless DNS check timed out.",
  )
  assert_eq(
    @ui.ZhCN.service_notices(checks, sampled_at=104UL, uptime=105UL),
    "有线 DNS 检查超时。\n无线 DNS 检查超时。",
  )
  assert_eq(
    @ui.En.service_notices(
      Some([{ ..lan, condition: Ready, }, forwarding]),
      sampled_at=105UL,
      uptime=106UL,
    ),
    "The last check for Wired DHCP and DNS is stale.",
  )
  assert_eq(
    @ui.ZhCN.service_notices(Some([forwarding]), sampled_at=124UL, uptime=100UL),
    "IPv4 转发 的检查结果已过期。",
  )
  for at in [None, Some(101UL)] {
    assert_eq(
      @ui.En.service_notices(
        Some([
          { ..lan, condition: Ready, at, },
          { ..radio, condition: Disabled, },
        ]),
        sampled_at=100UL,
        uptime=101UL,
      ),
      "Could not check Wired DHCP and DNS.",
    )
  }
}
