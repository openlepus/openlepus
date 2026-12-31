///|
test "only terminal stat states count as an exit even with deceptive comm" {
  assert_true(live_direct_child("3 (worker) Z 2) T 1 2 3"))
  for
    stat in [
      "3 (worker) S 1) S 11 2 3", "3 (worker) Z 1 2 3", "3 (worker) X 1 2 3", "3 (worker) S",
      "",
    ] {
    assert_false(live_direct_child(stat))
  }
  assert_true(exited_stat("3 (dnsmasq) Z 1 2 3\n"))
  assert_true(exited_stat("3 (worker) name) X 1 2 3\n"))
  for
    stat in [
      "3 (worker) Z name) S 1 2 3\n", "3 (dnsmasq) T 1 2 3\n", "3 (dnsmasq) R 1 2 3\n",
      "3 (dnsmasq) D 1 2 3\n", "3 (dnsmasq) ZZ 1 2", "Z 3 1 2", "",
    ] {
    assert_false(exited_stat(stat))
  }
}

///|
async test "an exited child releases its identity before wait and a stale PID cannot signal a different worker" {
  let root = @fs.tmpdir(prefix="openlepus-daemon")
  defer @fs.remove(root, recursive=true)
  let config = root + "/config"
  let pid_file = root + "/pid"
  @fs.write_text(config, "")
  let daemon : Daemon = Radio(program="cat", pid_file~, config_arg=config)
  let foreign : Daemon = Radio(
    program="cat",
    pid_file~,
    config_arg=config + "-other",
  )
  let child = @process.spawn_orphan(
    "/bin/cat",
    ["-", config],
    stdin=FeedFromParent,
  )
  defer child.close()
  defer child.stdin.close()
  let pid = child.pid.to_string()
  @fs.write_text(pid_file, pid)
  assert_eq(daemon.pid(), Some(child.pid))
  let rejected = try {
    ignore(foreign.signal(Terminate))
    false
  } catch {
    err if @async.is_being_cancelled() => raise err
    _ => true
  }
  assert_true(rejected)
  assert_eq(daemon.pid(), Some(child.pid))
  child.stdin.close()
  @async.with_timeout(2000, () => {
    while !exited(pid) {
      @async.sleep(1)
    }
  })
  assert_true(exited_stat(@fs.read_text("/proc/" + pid + "/stat")))
  assert_eq(daemon.status(), Drifted)
  assert_eq(daemon.signal(Terminate), None)
  let replacement = @process.spawn_orphan(
    "/bin/cat",
    ["-", config],
    stdin=FeedFromParent,
  )
  defer replacement.close()
  defer replacement.stdin.close()
  // The old PID is still recorded. A live replacement must block another
  // launch until the new PID file and the command agree.
  let conflict = try {
    ignore(daemon.pid())
    false
  } catch {
    err if @async.is_being_cancelled() => raise err
    _ => true
  }
  assert_true(conflict)
  @fs.write_text(pid_file, replacement.pid.to_string())
  assert_eq(daemon.pid(), Some(replacement.pid))
  replacement.stdin.close()
  assert_eq(replacement.wait(), 0)
  assert_eq(child.wait(), 0)
}

///|
test "the shared worker has a fixed role, executable and PID argument" {
  let tail = "--pid-file=/run/dhcp.pid\u0000eth0\u000010.42.0.1\u0000255.255.255.0\u000010.42.0.100\u000010.42.0.150\u0000"
  let path = "/sbin/lepus"
  let worker = path + "\u0000dhcpd\u0000" + tail
  let lan = Daemon::Dhcpd(Lan)
  assert_true(lan.native_command(path, worker, shared=true))
  let board = worker.replace_all(old="eth0", new="lan0")
  assert_true(lan.native_command(path, board, shared=true, uplink=Some("wan")))
  assert_false(
    lan.native_command(path, board, shared=true, uplink=Some("eth1")),
  )
  assert_false(
    lan.native_command(path, worker, shared=true, uplink=Some("wan")),
  )
  assert_false(lan.native_command(path, worker, shared=false))
  assert_false(lan.native_command("/other/lepus", worker, shared=true))
  for
    role in [
      "network", "manager", "httpd", "dhcp", "dnsd", "renew", "bound", "",
    ] {
    assert_false(
      lan.native_command(
        path,
        path + "\u0000" + role + "\u0000" + tail,
        shared=true,
      ),
    )
  }
  let solo = "/usr/sbin/lepus-dhcpd"
  assert_true(lan.native_command(solo, solo + "\u0000" + tail, shared=false))
}

///|
test "each DHCP provider matches only its own command and PID file" {
  for profile in ["dhcp", "native"] {
    let services = Listeners::new(Radio, option=Some(profile))
    let radio = services.worker(Dhcp)
    let lan = daemon(Lan, Dhcp, Split, option=Some(profile))
    assert_eq(radio.pidfile(), "/run/wlan-dhcp.pid")
    assert_eq(lan.pidfile(), "/run/dhcp.pid")
    let args = services.radio_args(Dhcp)
    for shared in [false, true] {
      let (exe, prefix) = radio.entry(shared~)
      let command = [exe, ..prefix, ..args, ""].join("\u0000")
      assert_true(radio.native_command(exe, command, shared~))
      assert_false(lan.native_command(exe, command, shared~))
      for
        (old, replacement) in [
          (radio.pidfile(), lan.pidfile()),
          ("wlan0", "eth0"),
          ("10.43.0.20", "10.42.0.20"),
        ] {
        let stale = command.replace_all(old~, new=replacement)
        assert_false(radio.native_command(exe, stale, shared~))
        assert_false(lan.native_command(exe, stale, shared~))
      }
    }
  }
}

///|
test "the HTTPS PID cannot identify the manager or a sibling role" {
  assert_true(
    httpd_command(
      "/sbin/httpd", "/sbin/httpd", "/sbin/httpd\u000010.42.0.1\u0000",
    ),
  )
  assert_false(
    httpd_command(
      "/sbin/httpd", "/sbin/httpd", "/sbin/httpd\u0000httpd\u000010.42.0.1\u0000",
    ),
  )
  for
    path in [
      "/router", "/sbin/lepus-manager", "/sbin/lepus-system", "/sbin/lepus",
    ] {
    let start = path + "\u0000"
    let command = start + "httpd\u000010.42.0.1\u0000"
    assert_true(httpd_command(path, path, command))
    assert_false(httpd_command(path, "/other", command))
    for
      cmd in [
        start,
        start + "manager\u0000",
        start + "https\u000010.42.0.1\u0000",
        start + "network\u0000",
        command + "extra\u0000",
        start + "httpd\u0000\u0000",
      ] {
      assert_false(httpd_command(path, path, cmd))
    }
  }
}
