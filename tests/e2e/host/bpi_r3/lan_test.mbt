///|
let initial_settings =
  #|{"wan_mode":"Static","wan":"192.0.2.2","wan_prefix":24,"gateway":"192.0.2.1","resolver":"192.0.2.1","lan":"10.42.0.1","lan_prefix":24,"first":"10.42.0.100","last":"10.42.0.150","allow_http":true}

///|
async fn online(
  b : Board,
  l : @network.Link,
  ip : Bytes,
  phase : String,
) -> Unit {
  let mac = @hex.decode(
    mac_at(b.dir, "mdio-bus/switch@31/ports/port@0").replace_all(
      old=":",
      new="",
    ),
  )
  let wan = @socket.Tcp::connect(@socket.Addr::parse("127.0.0.1:" + b.wan))
  defer wan.close()
  let resolver = b"\xc0\x00\x02\x01"
  let source = b"\xc0\x00\x02\x02"
  let value = Some(b"\xcb\x00\x71\x07")
  let peer = @network.client(21)
  @network.frame(
    wan,
    @lab.join_bytes([
      @network.all,
      peer,
      b"\x08\x06\x00\x01\x08\x00\x06\x04\x00\x01",
      peer,
      resolver,
      Bytes::make(6, 0),
      source,
    ]),
  )
  async fn receive(arp : Bool) -> Bytes {
    @async.with_timeout(10000, () => {
      for ;; {
        let f = @network.packet(wan)
        if f.length() < 42 {
          continue
        }
        if @lab.u16(f, 12) == 0x806 && f[38:42] == resolver[:] {
          if @lab.u16(f, 20) == 1 {
            @network.frame(
              wan,
              @lab.join_bytes([
                mac, peer, b"\x08\x06\x00\x01\x08\x00\x06\x04\x00\x02", peer, resolver,
                mac, source,
              ]),
            )
          } else if arp && f[28:32] == source[:] {
            break f[22:28].to_owned()
          }
        }
        if @lab.u16(f, 12) == 0x800 && f[23] == 17 && @lab.u16(f, 36) == 53 {
          assert_true(
            f[:6] == peer[:] &&
            f[6:12] == mac[:] &&
            f[26:30] == source[:] &&
            f[30:34] == resolver[:],
          )
          break f
        }
      }
    })
  }
  assert_eq(receive(true), mac)
  for direct in [false, true] {
    let seq = l.next_id()
    let q = @network.question(
      seq,
      (if direct { "route." } else { "resolver." }) + phase + ".example",
    )
    let target = if direct { resolver } else { @network.router_ip }
    @network.udp(
      l.socket,
      @network.client(10),
      l.gateway,
      ip,
      target,
      49156,
      53,
      q,
    )
    let f = receive(false)
    let data = f[42:34 + @lab.u16(f, 38)].to_owned()
    if direct {
      assert_eq(f[22], 63)
      assert_eq(data, q)
    } else {
      assert_true(data[2:] == q[2:])
    }
    @network.udp(
      wan,
      peer,
      mac,
      resolver,
      source,
      53,
      @lab.u16(f, 34),
      @network.answer(data, value, auth=false),
    )
    assert_eq(
      l.receive(10, ip, 53, src=target),
      @network.answer(q, value, auth=false),
    )
  }
}

///|
/// Own the loopback port before QEMU or the capture mirror allocates sockets.
/// Each cold boot gets a new connection, independent of the previous guest.
#callsite(autofill(loc))
async fn lease_boot(
  loc~ : SourceLoc,
  dir : String,
  action : async (Board, @network.Link) -> Unit,
  upstream~ : Bool = false,
  seq~ : Int32 = 0,
) -> Unit {
  let listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer listener.close()
  boot(
    dir,
    b => {
      let l = link(b, seq~, listener~)
      defer l.socket.close()
      action(b, l)
    },
    loc~,
    upstream~,
    lan_listener=listener,
  )
}

///|
async test "LAN leases survive WAN loss, NAT reconnection and confirmed pool changes across cold boots" {
  let target = @env.get_env_var("OPENLEPUS_BPI_R3_TARGET").unwrap_or("")
  let hardware = target == "hardware"
  card(
    target,
    dir => {
      if hardware {
        let state = dir + "/seed.ext4"
        @fs.write_binary(dir + "/settings", @utf8.encode(initial_settings))
        ignore(
          run("dd", [
            "if=" + dir + "/sd.img",
            "of=" + state,
            "bs=1M",
            "skip=80",
            "count=32",
            "status=none",
          ]),
        )
        ignore(
          run("debugfs", [
            "-w",
            "-R",
            "write " + dir + "/settings settings",
            state,
          ]),
        )
        ignore(
          run("dd", [
            "if=" + state,
            "of=" + dir + "/sd.img",
            "bs=1M",
            "seek=80",
            "conv=notrunc",
            "status=none",
          ]),
        )
      }
      let mut ip = b""
      lease_boot(
        dir,
        (b, l) => {
          ip = l.bind(10, "Desk")
          l.lookup(10, ip, "desk", Some(ip))
          online(b, l, ip, "first")
          let q = @network.question(500, "offline.example")
          @network.udp(
            l.socket,
            @network.client(10),
            l.gateway,
            ip,
            @network.router_ip,
            49156,
            53,
            q,
          )
          assert_eq(l.receive(10, ip, 53), @network.answer(q, None, auth=false))
          ignore(l.request(10, "Desk", 3, Some(ip), unicast=true))
          l.lookup(10, ip, "desk", Some(ip))
          online(b, l, ip, "reconnected")
          l.quiet()
        },
        upstream=true,
      )
      lease_boot(dir, seq=100, (_, l) => {
        l.resolve(10, ip)
        l.lookup(10, ip, "desk", Some(ip))
        ignore(l.request(10, "", 3, Some(ip)))
        l.quiet()
      })
      for which in ["trial", "saved"] {
        boot(
          dir,
          b => {
            b.dashboard(
              if hardware {
                "device-hardware"
              } else {
                "device"
              },
              scenario="r3-" + which,
              extra={
                "OPENLEPUS_ADDRESS": "10.42.0." + ip[3].to_string(),
                "OPENLEPUS_INITIAL": initial_settings,
              },
            )
          },
          web=true,
        )
      }
    },
    deadline=480000,
  )
}

///|
async test "all four copper LAN ports share one gateway, lease pool and DNS zone" {
  card(@env.get_env_var("OPENLEPUS_BPI_R3_TARGET").unwrap_or(""), dir => {
    boot(
      dir,
      b => {
        let first = link(b)
        defer first.socket.close()
        let desk = first.bind(10, "Desk")
        let addresses = [desk]
        assert_eq(b.extra_lan.length(), 3)
        for i, port in b.extra_lan {
          let n = 11 + i
          let peer = link({ ..b, port, }, seq=n * 100, gateway=first.gateway)
          defer peer.socket.close()
          let name = "peer" + n.to_string()
          let address = peer.bind(n, name)
          assert_false(addresses.contains(address))
          addresses.push(address)
          peer.lookup(n, address, "desk", Some(desk))
          first.lookup(10, desk, name, Some(address))
          // Exchange untagged experimental Ethernet frames without the router.
          let broadcast = @network.all +
            @network.client(n) +
            b"\x88\xb5" +
            Bytes::make(46, n.to_byte())
          @network.frame(peer.socket, broadcast)
          expect_frame(first.socket, broadcast)
          let reply = @network.client(n) +
            @network.client(10) +
            b"\x88\xb5" +
            Bytes::make(46, 10)
          @network.frame(first.socket, reply)
          expect_frame(peer.socket, reply)
        }
      },
      spare=true,
      upstream=true,
    )
  })
}

///|
async fn expect_frame(socket : @socket.Tcp, expected : Bytes) -> Unit {
  @async.with_timeout(3000, () => {
    while @network.packet(socket) != expected {
      continue
    }
  })
}
