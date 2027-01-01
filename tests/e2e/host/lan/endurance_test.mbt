///|
/// One run belongs to one guest. Compare elapsed intervals within each
/// clock domain. A restarted observer cannot continue a previous file.
priv struct Reading {
  boot : String
  guest_ms : Int64
  host_ms : Int64
}

///|
const PERIOD_MS = 15000L

///|
fn Reading::advance(self : Reading, next : Reading?) -> Reading raise {
  guard next is Some(sample) else { fail("observer unavailable") }
  guard self.boot != "" && sample.boot == self.boot else {
    fail("guest changed")
  }
  for
    elapsed in [sample.guest_ms - self.guest_ms, sample.host_ms - self.host_ms] {
    guard elapsed > 0L && elapsed <= PERIOD_MS + 5000L else {
      fail("sampling gap")
    }
  }
  sample
}

///|
test "resource continuity rejects an observer exit, reboot and missed interval" {
  let a : Reading = { boot: "a", guest_ms: 1000L, host_ms: 51000L, }
  let b : Reading = { boot: "a", guest_ms: 16000L, host_ms: 66000L, }
  assert_eq(a.advance(Some(b)).guest_ms, 16000L)
  for
    bad in [
      None,
      Some({ ..b, boot: "b", }),
      Some({ ..b, guest_ms: 0L, }),
      Some({ ..b, host_ms: 81000L, }),
      Some({ ..b, guest_ms: 31000L, }),
    ] {
    assert_true((Some(a.advance(bad)) catch { _ => None }) is None)
  }
}

///|
fn Census::resources(self : Census) -> String raise {
  guard self.processes > self.children.length() &&
    self.observer_ticks >= 0L &&
    self.observer > 0 &&
    self.boot.length() == 36 &&
    self.at > 0L else {
    fail("incomplete guest sample")
  }
  let roles = []
  for name, fields in self.children {
    let values = []
    for key in ["pid", "start", "ticks", "pss", "fds"] {
      let n = @string.parse_int64(fields[key])
      guard n >= 0L && (key != "fds" || n > 0L) else {
        fail("invalid guest counter")
      }
      values.push(n.to_string())
    }
    roles.push(name + "=" + values.join(","))
  }
  "uptime_ms=\{self.at} processes=\{self.processes} used_kib=\{self.used} observer_ticks=\{self.observer_ticks} observer_kib=\{self.observer} " +
  roles.join(" ")
}

///|
/// Opt in after building a native observer and wired guest at one revision.
/// The result is complete only with a final record. No automatic resume.
async test "uninterrupted wired guest and client history" {
  guard @env.get_env_var("OPENLEPUS_SOAK_MINUTES") is Some(duration) else {
    return
  }
  let minutes = @string.parse_int(duration)
  guard minutes >= 1 &&
    minutes <= 4320 &&
    @lab.profile() == "native" &&
    @env.get_env_var("OPENLEPUS_E2E_CAPTURE") != Some("1") &&
    @env.get_env_var("OPENLEPUS_SOAK_REVISION") is Some(revision) &&
    revision.length() == 40 &&
    @hex.decode(revision).length() == 20 else {
    fail("invalid endurance inputs")
  }
  let budget = minutes * 60000
  let out = @fs.open(
    @lab.artifact("endurance.log"),
    mode=WriteOnly,
    create_mode=CreateNew,
    permission=0o600,
  )
  defer out.close()
  async fn emit(line : String) -> Unit {
    guard line.length() <= 2048 else { fail("oversized sample") }
    out.write(@utf8.encode(line + "\n"))
    out.sync()
  }
  emit(
    "revision=\{revision} minutes=\{minutes} period_ms=\{PERIOD_MS} role=pid,start_ticks,cpu_ticks,pss_kib,fds client_ms=dhcp,dns",
  )
  @lab.isolated(timeout=budget + 120000, (group, dir) => {
    let args = provider_args(dir)
    let listener = lan_listener(args)
    defer listener.close()
    let vm = @lab.console(group, args)
    defer @async.protect_from_cancel(() => vm.machine.stop())
    ignore(vm.until("^routing ready wan=eth1 lan=eth0$"))
    let socket = listener.accept()
    defer socket.close()
    let link = @network.Link::new(
      socket,
      b"\x52\x54\x00\x00\x12\x01",
      timeout=2000,
    )
    let clients = [
      (10, "desk", link.bind(10, "desk")),
      (11, "phone", link.bind(11, "phone")),
    ]
    let start = @async.now()
    let mut previous : Reading? = None
    let mut baseline : Census? = None
    for index in 0..<=(budget.to_int64() / PERIOD_MS + 2L).to_int() {
      let delay = start + index.to_int64() * PERIOD_MS - @async.now()
      guard delay <= PERIOD_MS + 5000L else {
        emit(
          "interrupted sample=\{index} stage=host-clock host_ms=\{@async.now()}",
        )
        fail("host clock regressed")
      }
      if delay > 0L {
        @async.sleep(delay.to_int())
      }
      let now = @async.now()
      let mut stage = "observer"
      try {
        let sample = census(vm)
        let cost = @async.now() - now
        let current : Reading = {
          boot: sample.boot,
          guest_ms: sample.at,
          host_ms: now,
        }
        let summary = sample.resources()
        if previous is Some(last) {
          ignore(last.advance(Some(current)))
        }
        if baseline is Some(first) {
          first.compare(sample)
        } else {
          baseline = Some(sample)
          emit("guest=\{sample.boot} start_ms=\{now}")
        }
        previous = Some(current)
        let replies = []
        for (id, name, address) in clients {
          stage = "dhcp-\{id}"
          let sent = @async.now()
          assert_eq(
            link.request(id, name, 3, Some(address), unicast=true),
            address,
          )
          let ack = @async.now()
          stage = "dns-\{id}"
          link.lookup(id, address, name, Some(address))
          replies.push("client\{id}_ms=\{ack-sent},\{@async.now()-ack}")
        }
        emit(
          "sample=\{index} host_ms=\{now} collect_ms=\{cost} " +
          summary +
          " " +
          replies.join(" "),
        )
        if now - start >= budget.to_int64() &&
          sample.at - baseline.unwrap().at >= budget.to_int64() {
          emit(
            "complete samples=\{index+1} end_ms=\{@async.now()} uptime_ms=\{sample.at}",
          )
          return
        }
      } catch {
        err if @async.is_being_cancelled() => raise err
        err => {
          emit(
            "interrupted sample=\{index} stage=\{stage} host_ms=\{@async.now()}",
          )
          raise err
        }
      }
    }
    fail("guest duration incomplete")
  })
}
