///|
/// Send once, with no ARP warm-up. Read the worker counters only after
/// checking the client replies on each boot of the same settings disk.
async test "observe first DISCOVER and cold INIT-REBOOT delivery independently" {
  if @lab.profile() is ("native" | "dhcp") {
    @lab.isolated(timeout=120000, (group, dir) => {
      let mut address = None
      for returning in [false, true] {
        let args = router_args(
          dir,
          "mac80211_hwsim.radios=0 OPENLEPUS_DHCP_COUNTS=verify",
          reuse=returning,
        )
        let listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
        defer listener.close()
        @lab.link(
          args,
          "wan",
          "01:01",
          "server=on,addr.type=unix,addr.path=" +
          dir +
          (if returning { "/wan2" } else { "/wan1" }),
        )
        @lab.link(
          args,
          "lan",
          "02:01",
          "server=off,addr.type=inet,addr.host=127.0.0.1,addr.port=" +
          listener.local_addr().port.to_string(),
        )
        let vm = @lab.console(group, args)
        defer @async.protect_from_cancel(() => vm.machine.stop())
        ignore(vm.until("^routing ready wan=eth1 lan=eth0$"))
        let sock = listener.accept()
        defer sock.close()
        let link = @network.Link::new(
          sock,
          b"\x52\x54\x00\x00\x02\x01",
          timeout=10000,
        )
        if returning {
          let ack = link.request(1, "", 3, address)
          assert_eq(Some(ack), address)
          link.resolve(1, ack)
        } else {
          address = Some(link.bind(1, ""))
          ignore(link.request(1, "", 3, address, unicast=true))
          ignore(link.request(1, "", 8, address, unicast=true))
          ignore(link.request(2, "", 3, Some(b"\x0a\x2b\x00\x64"), nak=true))
        }
        let total = if returning { "1" } else { "5" }
        let prefix = "dhcp counts received=" + total + " "
        assert_eq(
          vm.until("^" + prefix, timeout=10000),
          prefix +
          "recv_error=0 unavailable=0 suppressed=0 send_failed=0 sent=" +
          total,
        )
        link.quiet()
      }
    })
  }
}
