///|
fn counters(line : String) -> Map[String, Int32] raise {
  let out : Map[String, Int32] = Map([])
  for token in line.split(" ") {
    if token.split("=").to_array() is [key, value] &&
      value.iter().all(c => c is ('0'..<='9')) &&
      !value.is_empty() {
      out[key.to_owned()] = @string.parse_int(value)
    }
  }
  out
}

///|
fn linux(image : String, args : String) -> Array[String] {
  [
    "-machine",
    "virt,accel=tcg",
    "-cpu",
    "cortex-a57",
    "-m",
    "256M",
    "-nodefaults",
    "-no-user-config",
    "-display",
    "none",
    "-monitor",
    "none",
    "-serial",
    "stdio",
    "-device",
    "virtio-rng-device",
    "-no-reboot",
    "-kernel",
    @lab.artifact("kernel/out/arch/arm64/boot/Image"),
    ..@lab.root_disk(image),
    "-append",
    "console=ttyAMA0 earlycon=pl011,0x09000000 " +
    @lab.root_args +
    " mac80211_hwsim.radios=0 " +
    args,
  ]
}

///|
fn nic(
  id : String,
  port : String,
  mac : String,
  listen~ : Bool = true,
) -> Array[String] {
  [
    "-netdev",
    "stream,id=" +
    id +
    ",server=" +
    (if listen { "on" } else { "off" }) +
    ",addr.type=inet,addr.host=127.0.0.1,addr.port=" +
    port,
    "-device",
    "virtio-net-device,netdev=" + id + ",mac=52:54:00:00:" + mac,
  ]
}

///|
async fn sample(vm : @lab.Console, peer : String, media : String) -> Unit {
  let idle = vm.until("^probe ")
  assert_true(idle.has_prefix("probe idle peer=" + peer + " "), msg=idle)
  let warm = counters(idle)
  if media != "" {
    assert_eq(vm.until("^probe "), "probe media=" + media)
  }
  let load = vm.until("^probe ")
  assert_true(
    load.has_prefix("probe load peer=" + peer + " runs=26 "),
    msg=load,
  )
  let obs = counters(load)
  for row in [warm, obs] {
    if peer == "control" {
      assert_eq(row["ack_ms"] + row["timer_ms"], 0)
    } else {
      assert_true(
        row["ack_ms"] < 2000 && row["timer_ms"] >= 175 && row["timer_ms"] < 2000,
      )
    }
  }
  if peer != "linux" {
    assert_true(obs["http_ms"] < 3000 && obs["first_ms"] < 3000)
    assert_true(obs["heartbeat_ms"] >= 4000 && obs["heartbeat_ms"] < 10000)
  }
  assert_eq(vm.until("^probe "), "probe pass peer=" + peer)
}

///|
async fn probe_client(
  group : @async.TaskGroup,
  port : String,
  peer : String,
  media~ : String = "",
  server? : @lab.Console,
) -> Unit {
  let vm = @lab.console(
    group,
    [
      ..linux(
        @lab.artifact("lab.sqfs"),
        "OPENLEPUS_STATION=verify OPENLEPUS_ROLE=probe-client OPENLEPUS_PROBE_PEER=" +
        peer,
      ),
      ..nic("lan", port, "03:02", listen=false),
    ],
  )
  defer @async.protect_from_cancel(() => vm.machine.stop())
  sample(vm, peer, media)
  if server is Some(s) {
    s.send("restart")
    ignore(s.until("^init: reaped pid="))
    ignore(s.until("^probe server ready$"))
    vm.send("restart")
    sample(vm, peer, media)
  }
}

///|
async fn probe_linux() -> Unit {
  @async.with_timeout(90000, () => {
    @async.with_task_group(group => {
      let port = @lab.free_port()
      let server = @lab.console(
        group,
        [
          ..linux(
            @lab.artifact("lab.sqfs"),
            "OPENLEPUS_STATION=verify OPENLEPUS_ROLE=probe-server",
          ),
          ..nic("lan", port, "03:01"),
        ],
      )
      defer @async.protect_from_cancel(() => server.machine.stop())
      ignore(server.until("^probe server ready$"))
      probe_client(group, port, "linux", server~)
    })
  })
}

///|
async test "portable service survives worker restart or firmware load" {
  let release = @lab.reserve(Pair)
  defer release()
  let profile = @env.get_env_var("OPENLEPUS_PROBE_TARGET").unwrap_or("linux")
  if profile == "linux" {
    probe_linux()
  } else {
    probe_firmware(profile)
  }
}
