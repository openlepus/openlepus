///|
async test "gateway probes distinguish replies, silence and operational failure" {
  assert_eq(ping_with("192.0.2.1", _ => @icmp.Reply(12L)), Reply)
  assert_eq(ping_with("192.0.2.1", _ => @icmp.NoReply), NoReply)
  assert_eq(ping_with("192.0.2.1", _ => fail("send failed")), Unverified)
  assert_eq(
    @async.with_timeout(2500, () => {
      ping_with("192.0.2.1", _ => {
        @async.sleep(2000)
        @icmp.NoReply
      })
    }),
    NoReply,
  )
}

///|
async test "gateway probe cancellation is not reported as an observation" {
  let cancelled = try {
    @async.with_timeout(20, () => {
      ping_with("192.0.2.1", _ => {
        @async.sleep(1000)
        @icmp.NoReply
      })
    })
    |> ignore
    false
  } catch {
    _ => true
  }
  assert_true(cancelled)
}

///|
test "only an explicit AP state can establish readiness" {
  assert_eq(ap_readiness("state=ENABLED\nssid=example\n"), Ready)
  assert_eq(ap_readiness("state=DISABLED"), Unready)
  for
    text in [
      "", "FAIL", "state=ENABLED?", "other_state=ENABLED", "state=DISABLED\nstate=ENABLED",
    ] {
    assert_eq(ap_readiness(text), Unknown)
  }
}

///|
test "a departed, unauthorized or repeated station cannot add a client" {
  let records =
    #|02:00:00:00:01:00
    #|flags=[AUTH][ASSOC]
    #|02:00:00:00:02:AB
    #|flags=[AUTH][ASSOC][AUTHORIZED]
    #|inactive_msec=4
    #|02:00:00:00:02:ab
    #|flags=[AUTH][ASSOC][AUTHORIZED]
    #|02:00:00:00:03:00
    #|flags=[AUTH][AUTHORIZED]
  assert_eq(associated(records), Some(["02:00:00:00:02:ab"]))
  assert_eq(associated("02:00:00:00:02:ab\nflags=[AUTH]"), Some([]))
  assert_eq(associated(""), Some([]))
  for
    invalid in [
      "FAIL", "FAIL=1", "not a station", "flags=[ASSOC][AUTHORIZED]", "02:00:00:00:02:ab",
      "02:00:00:00:02:ab\n02:00:00:00:02:cd\nflags=[ASSOC][AUTHORIZED]",
    ] {
    assert_eq(associated(invalid), None)
  }
}

///|
async test "a station walk accepts an empty datagram only at a record boundary" {
  let first = "02:00:00:00:01:00"
  let second = "02:00:00:00:02:00"
  let flags = "\nflags=[ASSOC][AUTHORIZED]\n"
  let requests = []
  let records = station_records(command => {
    requests.push(command)
    match requests.length() {
      1 => first + flags
      2 => second + flags
      _ => ""
    }
  })
  assert_eq(requests, ["STA-FIRST", "STA-NEXT " + first, "STA-NEXT " + second])
  assert_eq(associated(records), Some([first, second]))
  assert_eq(associated(station_records(_ => "")), Some([]))
  for
    bad in [
      "FAIL\n",
      first + flags,
      second + flags + first + flags,
      second + "\ninactive_msec=1\n",
    ] {
    let result = Some(
      station_records(cmd => {
        if cmd == "STA-FIRST" {
          first + flags
        } else {
          bad
        }
      }),
    ) catch {
      _ => None
    }
    assert_true(result is None)
  }
  let lost = Some(
    station_records(cmd => {
      if cmd == "STA-FIRST" {
        first + flags
      } else {
        fail("lost peer")
      }
    }),
  ) catch {
    _ => None
  }
  assert_true(lost is None)
}

///|
async test "a rebound radio socket invalidates replies even when the daemon stays alive" {
  let root = @fs.tmpdir(prefix="openlepus-radio")
  defer @fs.remove(root, recursive=true)
  let path = @utf8.encode(root + "/control\u0000")
  // Connect each socket to itself so both remain open across the rebind.
  let first = radio_connect(path, path)
  assert_true(first >= 0)
  let old = @raw_fd.RawFd(radio_fd(first))
  defer old.close()
  let original = radio_inode(path)
  check_radio_endpoint(path, original)
  assert_eq(radio_unlink(path), 0)
  let second = radio_connect(path, path)
  assert_true(second >= 0)
  let current = @raw_fd.RawFd(radio_fd(second))
  defer current.close()
  check_radio_endpoint(path, radio_inode(path))
  let accepted = try {
    check_radio_endpoint(path, original)
    true
  } catch {
    _ => false
  }
  assert_false(accepted)
}
