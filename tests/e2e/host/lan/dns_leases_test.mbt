///|
async fn removed(
  link : @network.Link,
  reader : Bytes,
  name : String,
  ip : Bytes,
  timeout~ : Int32 = 5000,
) -> Unit {
  link.lookup(20, reader, name, None, previous=ip, timeout~)
  // A transient empty snapshot is insufficient evidence of withdrawal.
  link.lookup(20, reader, "reader", Some(reader))
  link.lookup(20, reader, name, None)
}

///|
async fn during_exit(link : @network.Link, source : Bytes, ip : Bytes) -> Unit {
  let batch : Map[Int32, Bytes] = Map([])
  for _ in 0..<8 {
    let id = link.next_id()
    let q = @network.question(id, "New-Desk.lan.test")
    batch[id] = q
    @network.udp(
      link.socket,
      @network.client(20),
      link.gateway,
      source,
      @network.router_ip,
      49156,
      53,
      q,
    )
  }
  while !batch.is_empty() {
    guard @async.with_timeout_opt(300, () => link.receive(20, source, 53))
      is Some(reply) else {
      break
    }
    let id = @lab.u16(reply, 0)
    guard batch.get(id) is Some(q) else {
      fail("unexpected or duplicate DNS reply")
    }
    batch.remove(id)
    assert_eq(reply, @network.answer(q, Some(ip)))
  }
}

///|
async fn replace_worker(
  vm : @lab.Console,
  role : String,
  during? : async () -> Unit,
) -> Unit {
  async fn pid() {
    @string.parse_int(vm.command(role + "-status").split(" ").to_array()[0])
  }
  let before = pid()
  assert_true(before > 1)
  @async.with_task_group(g => {
    if during is Some(probe) {
      g.spawn_bg(probe)
    }
    ignore(vm.command("stop-lan-" + role))
  })
  @async.with_timeout(30000, () => {
    for ;; {
      let current = pid()
      if current != before && current > 1 {
        break
      }
      @async.sleep(150)
    }
  })
}

///|
async fn names(vm : @lab.Console, link : @network.Link) -> Unit {
  let reader = link.bind(20, "Reader")
  async fn check(name : String, value : Bytes?) {
    link.lookup(20, reader, name, value)
  }
  async fn rename(n : Int32, ip : Bytes, name : String) {
    ignore(link.request(n, name, 3, Some(ip), unicast=true))
  }
  async fn release(n : Int32, ip : Bytes) {
    ignore(link.request(n, "", 7, Some(ip), selected=true, unicast=true))
  }
  let desk = "dEsK"
  check("reader", Some(reader))
  check(desk, None)
  let ip = link.bind(1, "Desk")
  let start = @async.now()
  check(desk, Some(ip))
  println(
    "First DNS A after ACK and ARP in " +
    (@async.now() - start).to_string() +
    " ms",
  )
  link.lookup(20, reader, "desk", None, aaaa=true)
  let mut old = desk
  for name in ["New-Desk", "Desk", "Repeat-1", "Repeat-2", "Desk", "New-Desk"] {
    rename(1, ip, name)
    check(name, Some(ip))
    check(old, None)
    old = name
  }
  for role in ["dns", "dhcp"] {
    let during = if role == "dns" {
      Some(() => during_exit(link, reader, ip))
    } else {
      None
    }
    replace_worker(vm, role, during?)
    check("new-desk", Some(ip))
    check(desk, None)
  }
  let rival = link.bind(
    2,
    if link.reference {
      "NEW-DESK"
    } else {
      "NEW-DESK.lan.test."
    },
  )
  assert_not_eq(ip, rival)
  if !link.reference {
    removed(link, reader, "new-desk", ip)
    rename(2, rival, "Printer.LAN.TEST.")
    check("printer", Some(rival))
    check("new-desk", Some(ip))
    for
      invalid in ["printer_name", "printer.other.test", "printer.sub.lan.test"] {
      rename(2, rival, invalid)
      removed(link, reader, "printer", rival)
      check(invalid, None)
      rename(2, rival, "Printer")
      check("printer", Some(rival))
    }
    rename(2, rival, "origin.test")
    removed(link, reader, "printer", rival)
    check("origin.test", Some(b"\xc0\x00\x02\x01"))
    rename(2, rival, "rescue.test")
    check("rescue.test", None)
  } else {
    rename(20, reader, "Reader-2")
    check("reader-2", Some(reader))
    check("new-desk", Some(rival))
    rename(2, rival, "Foreign.elsewhere.test")
    check("foreign", Some(rival))
    check("foreign.elsewhere.test", None)
    check("new-desk", None)
    rename(1, ip, "New-Desk")
    check("new-desk", Some(ip))
    rename(20, reader, "Reader")
    check("reader", Some(reader))
  }
  release(2, rival)
  if link.reference {
    removed(link, reader, "foreign", rival)
  }
  release(1, ip)
  removed(link, reader, "new-desk", ip)
  assert_eq(link.bind(3, "Desk", requested=ip, seconds=8), ip)
  check(desk, Some(ip))
  check("new-desk", None)
  if link.reference {
    release(3, ip)
  }
  removed(
    link,
    reader,
    desk,
    ip,
    timeout=if link.reference { 5000 } else { 16000 },
  )
}

///|
async test "reconciles wired DHCP names in the local DNS zone" {
  if @lab.profile() is ("dns" | "native") {
    @lab.isolated(timeout=120000, (group, dir) => {
      let args = router_args(dir, "mac80211_hwsim.radios=0")
      let listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
      defer listener.close()
      @lab.link(
        args,
        "wan",
        "01:01",
        "server=on,addr.type=unix,addr.path=" + dir + "/wan",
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
      let socket = listener.accept()
      defer socket.close()
      names(
        vm,
        @network.Link::new(
          socket,
          b"\x52\x54\x00\x00\x02\x01",
          reference=@lab.profile() == "dns",
          ethernet_id=true,
          timeout=10000,
        ),
      )
    })
  }
}

///|
async test "restricts local names to the active DHCP pool across rollback" {
  if @lab.profile() is ("dns" | "native") {
    @lab.isolated(timeout=150000, (group, dir) => {
      let mut reader = None
      let address = b"\x0a\x2a\x00\x9b"
      wired_session(
        group,
        dir,
        "dns-pool",
        clients=[20, 21],
        last=155,
        check_lease=true,
        (vm, link, cmd) => {
          match cmd {
            "reader" => {
              reader = Some(link.bind(20, "Reader"))
              link.lookup(20, reader.unwrap(), "reader", reader)
            }
            "bind" => {
              assert_eq(link.bind(21, "Scope", requested=address), address)
              link.lookup(20, reader.unwrap(), "scope", Some(address))
            }
            "removed" => removed(link, reader.unwrap(), "scope", address)
            "restored" => {
              ignore(vm.until("^settings restored$", timeout=65000))
              link.lookup(20, reader.unwrap(), "reader", reader)
              link.lookup(20, reader.unwrap(), "scope", Some(address))
            }
            _ => fail("unknown DNS pool step " + cmd)
          }
          ""
        },
      )
    })
  }
}
