///|
test "the installed virt policy admits one extra NIC without broadening defaults" {
  for
    (wan, lan) in [
      ("eth0", "eth2"),
      ("eth2", "eth0"),
      ("eth1", "eth2"),
      ("eth2", "eth1"),
    ] {
    assert_false(@ports.wired(wan, lan))
    assert_true(@ports.wired(wan, lan, virt=true))
    assert_true(@ports.accepts_lan(lan, Some(wan), virt=true))
    assert_true(@ports.accepts_wan(wan, Some(lan), virt=true))
    assert_true(@ports.dns_worker(wan, lan, "board", Some(wan), virt=true))
  }
  for
    (wan, lan) in [
      ("eth2", "eth2"),
      ("eth3", "eth0"),
      ("wan", "eth2"),
      ("lo", "eth2"),
    ] {
    assert_false(@ports.wired(wan, lan, virt=true))
  }
  assert_false(@ports.accepts_lan("eth2", None))
  assert_true(@ports.accepts_lan("eth2", None, virt=true))
  assert_false(
    @ports.dns_worker("eth1", "eth2", "board", Some("eth0"), virt=true),
  )
}
