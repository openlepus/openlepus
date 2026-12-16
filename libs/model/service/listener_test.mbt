///|
test "only the current role, subnet and epoch may publish an observation" {
  let dns : @service.Runtime[(@service.Subnet, @service.Role), String] = @service.Runtime::new(
    (@service.Lan, @service.Dns),
    accepts=_ => true,
  ).unwrap()
  dns.start()
  let instance = @service.capture(dns)
  let initial = dns.snapshot()
  for
    foreign in [
      { ..instance, role: Dhcp, },
      { ..instance, subnet: Radio, },
      { ..instance, epoch: 0UL, },
    ] {
    assert_false(@service.observe(dns, foreign, Some("different service")))
  }
  assert_eq(initial, dns.snapshot())
  assert_true(@service.observe(dns, instance, Some("answer")))
  assert_eq(dns.since(initial.revision).unwrap().event, Published)
  dns.stop()
  assert_false(@service.observe(dns, instance, None))
  dns.start()
  assert_false(@service.observe(dns, instance, Some("late")))
  let current = @service.capture(dns)
  assert_true(@service.observe(dns, current, None))
  assert_eq(dns.snapshot().event, Failed)
  assert_true(@service.observe(dns, current, Some("new")))
  assert_eq(dns.snapshot().event, Recovered)
  assert_eq(dns.snapshot().metrics, { published: 2UL, failures: 1UL, })
}
