///|
async fn isolated_client(unicast : Bool, rebind : Bool) -> Unit {
  let listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer listener.close()
  let mode = if unicast {
    "stream,id=isolated,server=off,addr.type=inet,addr.host=127.0.0.1,addr.port=" +
    listener.local_addr().port.to_string()
  } else {
    "user,id=isolated,restrict=on"
  }
  @lab.fixture(
    "dhcpclient",
    "OPENLEPUS_DHCP_FIXTURE=1" +
    (if rebind { " OPENLEPUS_DHCP_REBIND=1" } else { "" }),
    [
      "-netdev", mode, "-device", "virtio-net-device,netdev=isolated,mac=52:54:00:12:34:56",
    ],
    (group, vm) => {
      let peer = if unicast {
        Some(
          @lab.upstream_connection(group, listener.accept(), unicast~, rebind~),
        )
      } else {
        None
      }
      if rebind {
        ignore(vm.until("DHCP CLIENT: WALL JUMP"))
        ignore(vm.until("DHCP CLIENT: REBOUND"))
      }
      ignore(vm.until("DHCP CLIENT: PASS", timeout=30000))
      if peer is Some(p) {
        assert_eq(p.acks, if rebind { 3 } else { 1 })
        if rebind {
          assert_true(p.renewals > 0 && p.rebindings > 0)
          assert_eq(p.replacements, 1)
        }
      }
    },
  )
}

///|
async test "native DHCP client handles broadcast on an isolated ARM64 link" {
  isolated_client(false, false)
}

///|
async test "native DHCP client handles unicast on an isolated ARM64 link" {
  isolated_client(true, false)
}

///|
async test "native DHCP client handles rebind on an isolated ARM64 link" {
  isolated_client(true, true)
}
