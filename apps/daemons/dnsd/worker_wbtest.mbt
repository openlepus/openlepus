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
  assert_eq(plan.wan, "wan")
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
  assert_eq(board.source, Static("192.0.2.1"))
  let lab = config(wired("lab", "lease"), Some("eth0"))
  assert_eq(lab.source, FromLease)
  let radio = config(wireless(), Some("wlan0"))
  assert_eq(radio.source, LocalOnly)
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
  assert_eq(config(swapped, Some("eth1")).wan, "eth0")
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
async test "only a lease worker consumes a bounded, complete snapshot for its WAN" {
  let root = @fs.tmpdir(prefix="lepus-dnsd")
  defer @fs.remove(root, recursive=true)
  let path = root + "/wan.servers"
  let board = config(wired("board", "192.0.2.1"), Some("eth0"))
  let radio = config(wireless(), Some("wlan0"))
  // Neither mode can depend on the lease file being present.
  assert_eq(board.snapshot(path), (Some("192.0.2.1:53"), None))
  assert_eq(radio.snapshot(path), (None, None))
  let worker = config(wired("lab", "lease"), Some("eth0"))
  @fs.write_text(path, "")
  assert_eq(worker.snapshot(path), (None, None))
  @fs.write_text(path, "server=192.0.2.9@eth1\n")
  assert_eq(worker.snapshot(path), (Some("192.0.2.9:53"), None))
  @fs.write_text(path, "server=192.168.100.101@eth1\n")
  assert_eq(worker.snapshot(path), (Some("192.168.100.101:53"), None))
  @fs.write_text(path, "server=192.0.2.9@eth1\nserver=192.0.2.8@eth1\n")
  assert_eq(worker.snapshot(path), (Some("192.0.2.9:53"), Some("192.0.2.8:53")))
  assert_eq(board.snapshot(path), (Some("192.0.2.1:53"), None))
  assert_eq(radio.snapshot(path), (None, None))
  for
    invalid in [
      "\n", "server=@eth1\n", "server=192.0.2.9@eth1", "server=192.0.2.9@eth0\n",
      "server=192.0.2.9@eth1\r\n", "server=192.0.2.9:53@eth1\n", "server=10.42.0.1@eth1\n",
      "server=0.1.2.3@eth1\n", "server=127.0.0.1@eth1\n", "server=192.0.2.9@eth1\nserver=192.0.2.9@eth1\n",
      "server=192.0.2.9@eth1\nserver=192.0.2.8@eth0\n", "server=192.0.2.9@eth1\nserver=10.42.0.1@eth1\n",
      "server=192.0.2.9@eth1\nserver=192.0.2.8@eth1", "server=1.1.1.1@eth1\nserver=2.2.2.2@eth1\nserver=3.3.3.3@eth1\n",
    ] {
    @fs.write_text(path, invalid)
    try worker.snapshot(path) catch {
      _ => ()
    } noraise {
      _ => fail("invalid resolver snapshot accepted")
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
