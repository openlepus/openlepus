///|
async fn tcp_ready(vm : @lab.Console, role : String) -> Unit {
  let prefix = "dns tcp " + role + " "
  assert_eq(vm.until("^" + prefix, timeout=60000), prefix + "ready")
}

///|
async test "serves DNS over TCP from both leased client interfaces" {
  @lab.isolated((group, dir) => {
    let probe = "OPENLEPUS_DNS_PROBE=verify"
    let args = router_args(dir, probe)
    let unix = ",addr.type=unix,addr.path=" + dir + "/"
    @lab.link(args, "wan", "01:01", "server=on" + unix + "wan")
    @lab.link(args, "lan", "02:01", "server=on" + unix + "lan")
    let router = @lab.console(group, args)
    defer @async.protect_from_cancel(() => router.machine.stop())
    ignore(router.until("routing ready"))
    let client = @lab.qemu(
      @lab.artifact("lab.cpio"),
      "OPENLEPUS_ROLE=lease OPENLEPUS_STATION=verify " + probe,
    )
    @lab.link(client, "lan", "02:02", "server=off" + unix + "lan")
    let peer = @lab.console(group, client)
    defer @async.protect_from_cancel(() => peer.machine.stop())
    @async.with_task_group(g => {
      g.spawn_bg(() => tcp_ready(peer, "wired"))
      tcp_ready(router, "wireless")
    })
  })
}
