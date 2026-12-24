///|
async test "typed netlink writes and observes an isolated ARM64 guest interface" {
  @lab.fixture(
    "netlink",
    "OPENLEPUS_NETLINK_FIXTURE=1",
    [
      "-netdev", "user,id=isolated,restrict=on", "-device", "virtio-net-device,netdev=isolated",
      "-netdev", "user,id=other,restrict=on", "-device", "virtio-net-device,netdev=other",
    ],
    (_, vm) => ignore(vm.until("NETLINK MUTATION: PASS", timeout=30000)),
  )
}
