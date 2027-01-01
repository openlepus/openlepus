///|
async test "DHCP-only Rescue keeps volatile leases separate from the returning Linux owner" {
  lease_handoff(dns=false)
}

///|
async test "Rescue with DNS returns leases and name ownership to Linux" {
  lease_handoff(dns=true)
}

///|
async fn lease_handoff(dns~ : Bool) -> Unit {
  let linux = b"\x0a\x2a\x00\x64"
  let rescue = b"\x0a\x00\x02\x20"
  let reserved = b"\x0a\x2a\x00\x67"
  async fn owner(link : @network.Link) -> Unit {
    if !dns && !link.scope.router {
      return
    }
    let router = link.scope.router
    for (name, kind) in [("rescue.test", 1), ("ready.openlepus.test", 16)] {
      let q = @network.question(link.next_id(), name, kind~)
      let record = if router && kind == 16 {
        @network.dns_record(16, b"\x05wired", ttl=0)
      } else if !router && kind == 1 {
        @network.dns_record(1, link.scope.server, ttl=0)
      } else {
        b""
      }
      dns_exchange(
        link,
        link.scope.first,
        q,
        @network.dns_answer(
          q,
          aa=true,
          ra=router,
          record~,
          code=if record.is_empty() { 3 } else { 0 },
        ),
      )
    }
  }
  @lab.isolated(topology=Exclusive, timeout=120000, (group, dir) => {
    @fs.mkdir(dir + "/seed")
    @fs.write_text(
      dir + "/seed/settings",
      (
        #|{"wan_mode":"Static","wan":"192.0.2.2","wan_prefix":24,"gateway":"192.0.2.1","resolver":"192.0.2.1","lan":"10.42.0.1","lan_prefix":24,"first":"10.42.0.100","last":"10.42.0.103","allow_http":true,"reservations":[{"mac":"52:54:00:00:13:03","address":"10.42.0.103"}]}
      ),
    )
    @network.wired_router(group, dir, small=true, handoff=true, first=true, l => {
      assert_eq(l.bind(1, "", requested=reserved), linux)
      owner(l)
    })
    @fs.remove(dir + "/seed", recursive=true)
    let disk = dir + "/state.img"
    let before = @fs.read_binary(disk)
    rescue_guest(
      group,
      dir,
      if dns {
        "rescue-dhcp-dns"
      } else {
        "rescue-dhcp"
      },
      "state",
      guest => {
        let l = guest.connect()
        defer l.socket.close()
        ignore(l.request(1, "", 3, Some(linux), nak=true))
        assert_eq(l.bind(1, ""), rescue)
        assert_eq(l.bind(3, ""), b"\x0a\x00\x02\x21")
        owner(l)
      },
    )
    assert_true(
      @fs.read_binary(disk) == before,
      msg="Rescue changed the Linux state disk",
    )
    @network.wired_router(
      group,
      dir,
      small=true,
      handoff=true,
      reuse=true,
      seeded=false,
      l => {
        assert_eq(l.bind(2, "", requested=linux), b"\x0a\x2a\x00\x65")
        ignore(l.request(1, "", 3, Some(rescue), nak=true))
        assert_eq(l.request(1, "", 3, Some(linux)), linux)
        l.resolve(1, linux)
        owner(l)
        assert_eq(l.bind(3, "", requested=b"\x0a\x2a\x00\x66"), reserved)
      },
    )
  })
}
