///|
async test "a frame assertion rejects the lifecycle wait and closes its stream" {
  @async.with_timeout(5000, () => {
    let listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer listener.close()
    let send = @socket.Tcp::connect(listener.local_addr())
    defer send.close()
    let peer = listener.accept()
    let failed = try {
      defer peer.close()
      send.write(b"\x00\x01\x00")
      send.write(b"\x00")
      ignore(@network.packet(peer))
      false
    } catch {
      Failure(_) => true
      err => raise err
    }
    assert_true(failed)
    assert_true(send.peek() is None)
  })
}

///|
async test "isolated DHCPv4 lifecycle, delivery and allocation" {
  @lab.isolated(timeout=90000, (group, dir) => {
    four_slots(dir)
    @network.wired_router(group, dir, first=true, small=true, link => {
      @network.check_dhcp(link)
    })
  })
}

///|
async test "avoid an occupied address on the LAN and renew after exhaustion" {
  if @lab.profile() is ("native" | "dhcp") {
    @lab.isolated(timeout=60000, (group, dir) => {
      four_slots(dir)
      @network.wired_router(group, dir, first=true, small=true, link => {
        @network.check_occupied(link)
      })
    })
  }
}

///|
async test "a short lease can renew while new clients wait for checks" {
  if @lab.profile() is ("native" | "dhcp") {
    @lab.isolated(timeout=60000, (group, dir) => {
      @network.wired_router(group, dir, first=true, seeded=false, link => {
        let ip = link.bind(1, "", seconds=8)
        @async.sleep(4000)
        let pending : Map[Bytes, @network.Exchange] = Map([])
        for n in 2..<47 {
          let req = link.send_dhcp(n, 1)
          pending[req.xid] = req
        }
        let renewal = link.send_dhcp(1, 3, ci=ip, unicast=true)
        let offered = [ip]
        let owners : Map[Bytes, Int32] = Map([])
        owners[ip] = 1
        for ;; {
          let f = link.next_response(owners, [], timeout=4000)
          let xid = f[46:50].to_owned()
          if xid == renewal.xid {
            assert_eq(link.verify(renewal, f), ip)
            println(
              "Renewal behind 45 DISCOVERs ms " +
              (@async.now() - renewal.sent).to_string(),
            )
            break
          }
          guard pending.get(xid) is Some(req) else {
            fail("unexpected or duplicate offer")
          }
          let addr = link.verify(req, f)
          assert_false(offered.contains(addr))
          offered.push(addr)
          pending.remove(xid)
        }
      })
    })
  }
}

///|
fn grant(opts : Map[Int32, Bytes]) -> Int32 raise {
  guard opts.get(51) is Some(sec) && sec.length() == 4 && @lab.u16(sec, 0) == 0 else {
    fail("missing lease")
  }
  let n = @lab.u16(sec, 2)
  guard n is (39 | 40) else { fail("unexpected grant") }
  for key in [58, 59] {
    if opts.get(key) is Some(timer) {
      assert_eq(
        timer,
        @lab.join_bytes([
          b"\x00\x00",
          @lab.word(if key == 58 { n / 2 } else { n * 7 / 8 }),
        ]),
      )
    }
  }
  n
}

///|
test "ACK timers use the whole seconds left at delivery" {
  fn word(n : Int32) {
    @lab.join_bytes([b"\x00\x00", @lab.word(n)])
  }
  for n in [39, 40] {
    let opts = { 51: word(n) }
    assert_eq(grant(opts), n)
    opts[58] = word(n / 2)
    opts[59] = word(n * 7 / 8)
    assert_eq(grant(opts), n)
    for key in [58, 59] {
      let bad = opts.copy()
      bad[key] = word(n)
      assert_true((Some(grant(bad)) catch { _ => None }) is None)
    }
  }
  for n in [0, 38, 41] {
    assert_true((Some(grant({ 51: word(n) })) catch { _ => None }) is None)
  }
  assert_true((Some(grant(Map([]))) catch { _ => None }) is None)
}

///|
struct Monitor {
  mut discovers : Int32
  mut renewals : Int32
  mut rebinds : Int32
  mut silent : Bool
  mut withheld : Int32
  mut address : Bytes?
  acks : Array[(Bytes, Int32)]
  trace : Array[String]
}

///|
fn Monitor::forward(self : Monitor, f : Bytes) -> Bool raise {
  if f.length() < 282 || @lab.u16(f, 12) != 0x800 || f[23] != 17 {
    return true
  }
  let udp = 14 + (f[14].to_int() & 15) * 4
  let port = @lab.u16(f, udp)
  if !(port is (67 | 68)) {
    return true
  }
  let len = @lab.u16(f, udp + 4)
  guard udp >= 34 && len >= 248 && udp + len <= f.length() else {
    fail("truncated DHCP packet")
  }
  if @lab.u16(f, udp + 6) != 0 {
    let pseudo = @lab.join_bytes([
      f[26:34].to_owned(),
      b"\x00\x11",
      @lab.word(len),
      f[udp:udp + len].to_owned(),
    ])
    assert_eq(@lab.checksum(pseudo), b"\x00\x00")
  }
  let msg = f[udp + 8:udp + len].to_owned()
  assert_true(msg[236:240] == b"\x63\x82\x53\x63"[:])
  let opts = @lab.dhcp_options(msg)
  let typ = opts[53][0]
  let xid = msg[4:8].to_owned()
  let broadcast = f[:6] == @network.all[:]
  if self.trace.length() < 40 {
    self.trace.push(
      "port=\{port} type=\{typ} xid=" +
      @hex.encode(xid) +
      " broadcast=\{broadcast} silent=\{self.silent}",
    )
  }
  if port == 68 {
    if typ == 1 {
      self.discovers += 1
    }
    if typ == 3 && msg[12:16] != b"\x00\x00\x00\x00"[:] {
      assert_eq(Some(msg[12:16].to_owned()), self.address)
      assert_false(opts.contains(50) || opts.contains(54))
      if broadcast {
        self.rebinds += 1
      } else {
        self.renewals += 1
      }
    }
  } else if self.silent {
    self.withheld += 1
    return false
  } else if typ == 5 {
    let address = msg[16:20].to_owned()
    if self.address is None {
      self.address = Some(address)
    }
    assert_eq(self.address, Some(address))
    self.acks.push((xid, grant(opts)))
    if self.acks.length() == 2 {
      assert_true(self.renewals > 0)
      self.silent = true
    }
  }
  true
}

///|
async fn lifecycle_link(
  group : @async.TaskGroup,
  args : Array[String],
  name : String,
  mac : String,
  run : async (@lab.Console, @socket.Tcp) -> Unit,
) -> Unit {
  let listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer listener.close()
  @lab.link(
    args,
    name,
    mac,
    "server=off,addr.type=inet,addr.host=127.0.0.1,addr.port=" +
    listener.local_addr().port.to_string(),
  )
  let vm = @lab.console(group, args, on_line=line => {
    if line.has_prefix("dhcp counts ") {
      println(line)
    }
  })
  defer @async.protect_from_cancel(() => vm.machine.stop())
  let socket = listener.accept()
  defer socket.close()
  run(vm, socket)
}

///|
async test "a LAN guest renews, rebinds, expires and recovers" {
  if @lab.profile() is ("native" | "dhcp") {
    @lab.isolated(timeout=120000, (group, dir) => {
      let args = router_args(
        dir, "mac80211_hwsim.radios=0 OPENLEPUS_DHCP_COUNTS=verify",
      )
      @lab.link(
        args,
        "wan",
        "01:01",
        "server=on,addr.type=unix,addr.path=" + dir + "/wan",
      )
      lifecycle_link(group, args, "lan", "02:01", (vm, router) => {
        ignore(vm.until("^routing ready wan=eth1 lan=eth0$"))
        let peer = @lab.qemu(
          @lab.artifact("lab.sqfs"),
          "OPENLEPUS_ROLE=lease OPENLEPUS_STATION=verify mac80211_hwsim.radios=0 OPENLEPUS_LEASE_LIFECYCLE=verify",
        )
        lifecycle_link(group, peer, "peer", "03:02", (client, down) => {
          let m : Monitor = {
            discovers: 0,
            renewals: 0,
            rebinds: 0,
            silent: false,
            withheld: 0,
            address: None,
            acks: [],
            trace: [],
          }
          defer println(m.trace.join("\n"))
          @async.with_task_group(g => {
            for (src, dst) in [(down, router), (router, down)] {
              g.spawn_bg(no_wait=true, () => {
                for ;; {
                  let frame = @network.packet(src)
                  if m.forward(frame) {
                    @network.frame(dst, frame)
                  }
                }
              })
            }
            async fn event(name : String, ms : Int32) {
              let prefix = "lifecycle " +
                name +
                " addressed=" +
                (name != "deconfig").to_string() +
                " at_ms="
              @string.parse_int(
                client
                .until("^" + prefix, timeout=ms)
                .strip_prefix(prefix)
                .unwrap(),
              )
            }
            ignore(event("bound", 50000))
            let renewed = event("renew", 30000)
            assert_eq(m.acks.length(), 2)
            let elapsed = event("deconfig", 50000) - renewed
            let promised = m.acks[1].1 * 1000
            assert_true(elapsed >= promised - 1000 && elapsed < promised + 5000)
            assert_true(m.renewals >= 2 && m.rebinds > 0 && m.withheld > 0)
            m.silent = false
            ignore(event("bound", 15000))
            assert_true(m.discovers >= 2)
            assert_eq(m.acks.length(), 3)
            assert_not_eq(m.acks[0].0, m.acks[2].0)
            println(
              "Lease lifetime \{elapsed} ms, renewals \{m.renewals}, rebindings \{m.rebinds}, withheld \{m.withheld}",
            )
          })
        })
      })
    })
  }
}
