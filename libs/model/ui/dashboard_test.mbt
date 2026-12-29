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
test "DNS panels have independent counter labels and local and upstream states" {
  assert_eq(@ui.page_topics([Dns]), [Network, Uptime])
  let messages : Array[@ui.Message] = [
    DnsTitle(Wired),
    DnsTitle(Wireless),
    DnsPeriod,
    DnsNoCounts,
    DnsNotReported,
    DnsUnavailable,
    DnsLocalOnly,
    DnsNoResolver,
    DnsUpstream(None),
  ]
  for metric in @ui.dns_metrics() {
    messages.push(DnsCount(metric))
    assert_not_eq(
      @ui.Element::DnsCount(Wired, metric).id(),
      @ui.Element::DnsCount(Wireless, metric).id(),
    )
  }
  for
    condition in [@model.Condition::Ready, Disabled, Drifted, TimedOut, Unknown] {
    messages.push(DnsLocal(condition))
  }
  for
    result in [
      @model.UpstreamResult::Answer,
      Timeout,
      Servfail,
      Refused,
      OtherFailure,
    ] {
    messages.push(DnsUpstream(Some(result)))
  }
  for message in messages {
    assert_false(@ui.En.text(message).is_empty())
    assert_false(@ui.ZhCN.text(message).is_empty())
    assert_not_eq(@ui.En.text(message), @ui.ZhCN.text(message))
  }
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

///|
test "compact lease panel IDs match the generated dashboard bindings" {
  assert_eq(@ui.Element::Leases.id(), @ui.LEASE_LIST_ID)
  assert_eq(@ui.Element::LeaseRow.id(), @ui.LEASE_ROW_ID)
}
