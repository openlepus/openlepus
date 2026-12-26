///|
async test "wired device leases to a single LAN peer with the port roles reversed" {
  isolated((group, dir) => {
    let router = boot_wired(group, dir, reversed=true)
    defer @async.protect_from_cancel(() => router.stop())
    ready(router, "routing ready wan=eth0 lan=eth1")
    let args = @lab.qemu(
      @lab.artifact("lab.sqfs"),
      "OPENLEPUS_STATION=verify OPENLEPUS_ROLE=lease",
    )
    @lab.link(
      args,
      "lan",
      "21:02",
      "server=off,addr.type=unix,addr.path=" + dir + "/lan",
    )
    let client = @lab.launch(group, "qemu-system-aarch64", args)
    defer @async.protect_from_cancel(() => client.stop())
    for ;; {
      if serial(client).strip_prefix("lease=10.42.0.") is Some(rest) {
        guard rest.strip_suffix(
            " mask=255.255.255.0 gateway=10.42.0.1 dns=10.42.0.1",
          )
          is Some(num) else {
          fail("invalid lease options")
        }
        let octet = @string.parse_int(num)
        assert_true(octet >= 100 && octet <= 150)
        break
      }
    }
  })
}
