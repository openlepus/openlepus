///|
fn wired(profile : String, source : String) -> Array[String] {
  [
    "lepus-dnsd", "--pid-file=/run/dns.pid", "eth0", "10.42.0.1", profile, source,
    "eth1",
  ]
}

///|
fn wireless() -> Array[String] {
  [
    "lepus-dnsd", "--pid-file=/run/wlan.pid", "wlan0", "10.43.0.1", "lab", "local",
    "-",
  ]
}

///|
fn local_answer(plan : Config, name : Bytes, kind : Byte) -> Bytes raise {
  let packet = b"\x00\x01\x00\x00\x00\x01\x00\x00\x00\x00\x00\x00" +
    name +
    Bytes::from_array([0, 0, kind, 0, 1])
  guard @dns.parse(packet) is Ask(query) &&
    query.answer_local(plan.records[:], tcp=false) is Some(reply) else {
    fail("missing local answer")
  }
  reply
}

///|
test "switch DNS requires board records and the exact WAN and LAN mapping" {
  assert_true(
    (Some(config(wireless(), Some("wlan0"), uplink=Some("wan"))) catch {
      _ => None
    })
    is None,
  )
  let input = wired("board", "lease")
  input[2] = "lan0"
  input[6] = "wan"
  let plan = config(input, Some("lan0"), uplink=Some("wan"))
  assert_eq(plan.binding.wan, Some("wan"))
  for
    (role, wan, uplink) in [
      ("lab", "wan", Some("wan")),
      ("board", "eth1", Some("wan")),
      ("board", "wan", Some("eth1")),
      ("board", "wan", None),
    ] {
    input[4] = role
    input[6] = wan
    assert_true(
      (Some(config(input, Some("lan0"), uplink~)) catch { _ => None }) is None,
    )
  }
}

///|
test "DNS accepts eth2 only under the installed virt policy" {
  let input = wired("board", "192.0.2.1")
  input[2] = "eth2"
  assert_true(
    (Some(config(input, Some("eth2"), uplink=Some("eth1"))) catch { _ => None })
    is None,
  )
  assert_true(
    (Some(config(input, Some("eth2"), uplink=Some("eth1"), virt=true)) catch {
      _ => None
    })
    is Some(_),
  )
  assert_true(
    (Some(config(input, Some("eth2"), uplink=Some("eth0"), virt=true)) catch {
      _ => None
    })
    is None,
  )
}

///|
test "the guest plan scopes the R4 marker and the lab-only origin by subnet" {
  let board = config(wired("board", "192.0.2.1"), Some("eth0"))
  assert_eq(board.pidfile, "/run/dns.pid")
  assert_eq(board.listen.to_string(), "10.42.0.1:53")
  assert_eq(board.binding.resolver, Static("192.0.2.1"))
  let lab = config(wired("lab", "lease"), Some("eth0"))
  assert_eq(lab.binding.resolver, FromLease)
  let radio = config(wireless(), Some("wlan0"))
  assert_eq(radio.binding.resolver, LocalOnly)
  let wired_local = config(wired("lab", "local"), Some("eth0"))
  assert_eq(wired_local.binding.resolver, radio.binding.resolver)
  assert_eq(wired_local.binding.subnet, Lan)
  assert_eq(radio.binding.subnet, Radio)
  assert_eq(radio.listen.to_string(), "10.43.0.1:53")
  assert_eq(radio.pidfile, "/run/wlan.pid")
  let ready = b"\x05ready\x09openlepus\x04test"
  for plan in [board, lab] {
    assert_true(local_answer(plan, ready, 16).has_suffix(b"\x05wired"))
  }
  assert_true(local_answer(radio, ready, 16).has_suffix(b"\x08wireless"))
  let origin = b"\x06origin\x04test"
  assert_eq(local_answer(board, origin, 1)[3] & 15, 3)
  for plan in [lab, radio] {
    assert_true(local_answer(plan, origin, 1).has_suffix(b"\xc0\x00\x02\x01"))
  }
}

///|
test "PID path, listener, LAN assignment and resolver policy form one launch plan" {
  fn reject(args : Array[String], lan : String?) -> Unit raise {
    try config(args, lan) catch {
      _ => ()
    } noraise {
      _ => fail("invalid worker accepted")
    }
  }
  let base = wired("lab", "lease")
  reject(base, None)
  reject(base, Some("eth1"))
  reject(base[:6].to_owned(), Some("eth0"))
  reject(base + ["extra"], Some("eth0"))
  for
    (index, value) in [
      (1, "--pid-file=/run/wlan.pid"),
      (1, "--pid-file=/run/other.pid"),
      (3, "0.0.0.0"),
      (3, "127.0.0.1"),
      (3, "::1"),
      (3, "010.42.0.1"),
      (4, "other"),
      (5, "10.42.0.1"),
      (5, "224.0.0.1"),
      (5, "server.example"),
      (5, "192.0.2.1:53"),
      (6, "-"),
      (6, "eth0"),
    ] {
    let args = base.copy()
    args[index] = value
    reject(args, Some("eth0"))
  }
  let swapped = base.copy()
  swapped[2] = "eth1"
  swapped[6] = "eth0"
  assert_eq(config(swapped, Some("eth1")).binding.wan, Some("eth0"))
  for
    (index, value) in [
      (1, "--pid-file=/run/dns.pid"),
      (3, "10.42.0.1"),
      (4, "board"),
      (5, "lease"),
      (5, "192.0.2.1"),
      (6, "eth1"),
    ] {
    let args = wireless()
    args[index] = value
    reject(args, Some("wlan0"))
  }
}

///|
test "only a lease worker accepts a complete set for the next generation" {
  let worker = config(wired("lab", "lease"), Some("eth0"))
  let pair : @router.Resolvers = {
    primary: Some("192.0.2.9"),
    alternate: Some("192.0.2.8"),
  }
  let empty : @router.Resolvers = { primary: None, alternate: None, }
  let frame = pair.encode(1UL)
  assert_eq(
    worker.lease(frame, 1UL),
    (Some("192.0.2.9:53"), Some("192.0.2.8:53")),
  )
  assert_eq(worker.lease(empty.encode(2UL), 2UL), (None, None))
  assert_eq(worker.lease(pair.encode(3UL), 3UL), worker.lease(frame, 1UL))
  for
    (plan, input, expected) in [
      (config(wired("board", "192.0.2.1"), Some("eth0")), frame, 1UL),
      (config(wireless(), Some("wlan0")), frame, 1UL),
      (worker, frame, 3UL),
      (worker, b"", 1UL),
      (worker, frame + b"!", 1UL),
      (worker, 1UL.to_be_bytes() + b"\x00\x00\x00\x00\x01\x01\x01\x01", 1UL),
      (worker, 1UL.to_be_bytes() + b"\x01\x01\x01\x01\x01\x01\x01\x01", 1UL),
      (worker, { ..pair, alternate: Some("10.42.0.1"), }.encode(1UL), 1UL),
      (worker, { ..pair, primary: Some("127.0.0.1"), }.encode(1UL), 1UL),
    ] {
    try plan.lease(input, expected) catch {
      _ => ()
    } noraise {
      _ => fail("invalid set accepted")
    }
  }
}

///|
async test "a changed LAN address cannot claim the PID path until its owner exits" {
  let root = @fs.tmpdir(prefix="lepus-dnsd-owner")
  defer @fs.remove(root, recursive=true)
  let base = config(wired("lab", "lease"), Some("eth0"))
  let first = { ..base, pidfile: root + "/dns.pid", }
  let next = { ..first, listen: endpoint("10.42.0.2"), }
  {
    let owner = first.claim()
    defer owner.close()
    @fs.write_text(first.pidfile, "42")
    let previous = @fs.open(first.pidfile, mode=ReadOnly)
    defer previous.close()
    @runtime.publish_pid(first.pidfile)
    assert_eq(previous.read_all(), b"42")
    assert_eq(@fs.read_text(first.pidfile), @linux.process_id().to_string())
    assert_false(@fs.exists(first.pidfile + ".tmp"))
    try next.claim() catch {
      _ => ()
    } noraise {
      duplicate => {
        duplicate.close()
        fail("duplicate owner")
      }
    }
  }
  let replacement = next.claim()
  defer replacement.close()
}

///|
extern "C" fn duplicate_channel(fd : Int32) -> Int32 = "dup"

///|
async test "DNS lease readback separates inspection sequence from cache generation" {
  let plan = config(wired("lab", "lease"), Some("eth0"))
  let empty : @roles.Resolvers = { primary: None, alternate: None, }
  let pair : @roles.Resolvers = {
    primary: Some("192.0.2.9"),
    alternate: Some("192.0.2.8"),
  }
  guard @roles.Inbox::channel() is Some(inbox) else { fail("missing channel") }
  defer inbox.close()
  let fd = inbox.fd()
  @async.with_timeout(3000, () => {
    serve(@socket.Addr::parse("127.0.0.1:0"), [], None, server => {
      @async.with_task_group(group => {
        let child = duplicate_channel(inbox.sender())
        guard child >= 0 else { fail("missing worker descriptor") }
        group.spawn_bg(no_wait=true, () => plan.readback(child, server))
        async fn expect(
          seq : Int64,
          generation : UInt64,
          pair : @roles.Resolvers,
        ) -> Unit {
          for ;; {
            match @roles.NativeMessage::receive(fd) {
              Idle => @async.sleep(1)
              reply => {
                assert_eq(
                  reply,
                  Resolved(seq, @linux.process_id(), { generation, pair, }),
                )
                return
              }
            }
          }
        }
        expect(1L, 1UL, empty)
        assert_true(
          @roles.inspect_dns(fd, 2L, install={ generation: 2UL, pair, }),
        )
        expect(2L, 2UL, pair)
        assert_true(@roles.inspect_dns(fd, 3L))
        expect(3L, 2UL, pair)
        assert_true(
          @roles.inspect_dns(fd, 4L, install={ generation: 3UL, pair: empty, }),
        )
        expect(4L, 3UL, empty)
        assert_true(
          @roles.inspect_dns(fd, 5L, install={ generation: 4UL, pair, }),
        )
        expect(5L, 4UL, pair)
        let next = 6UL.to_be_bytes()
        for
          bad in [
            next + pair.encode(4UL),
            5UL.to_be_bytes() + empty.encode(5UL),
            next + empty.encode(5UL) + b"!",
            next + b"!",
          ] {
          try plan.reconcile(server, 6L, bad) catch {
            _ => ()
          } noraise {
            _ => fail("unexpected lease update")
          }
          assert_eq(installed(server), { generation: 4UL, pair, })
        }
      })
    })
  })
}
