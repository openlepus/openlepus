///|
test "worker admits board interfaces separately from the listen address" {
  for
    (lan, wan) in [
      ("eth0", "eth1"),
      ("eth1", "eth0"),
      ("lan0", "wan"),
      ("br-lan", "wan"),
    ] {
    let plan = config(
      ["ntpd", "--pid-file=/run/ntp.pid", "10.42.0.1", "-"],
      Some(lan),
      Some(wan),
    )
    assert_false(plan.serve)
    assert_eq(plan.listen.to_string(), "10.42.0.1:123")
  }
  let rejected = try {
    ignore(
      config(
        ["ntpd", "--pid-file=/run/ntp.pid", "10.42.0.1", "lan"],
        Some("wan"),
        Some("lan0"),
      ),
    )
    false
  } catch {
    _ => true
  }
  assert_true(rejected)
}

///|
test "NTP accepts eth2 only under the installed virt policy" {
  let args = ["ntpd", "--pid-file=/run/ntp.pid", "10.42.0.1", "-"]
  assert_true(
    (Some(config(args, Some("eth2"), Some("eth1"))) catch { _ => None }) is None,
  )
  assert_true(
    (Some(config(args, Some("eth2"), Some("eth1"), virt=true)) catch {
      _ => None
    })
    is Some(_),
  )
  assert_true(
    (Some(config(args, Some("eth2"), Some("eth2"), virt=true)) catch {
      _ => None
    })
    is None,
  )
}

///|
test "publication identity distinguishes restored sources from an old attempt" {
  let a = sources("revision=1:10\n192.0.2.1@wan\n")
  let b = sources("revision=2:10\n192.0.2.1@wan\n")
  assert_eq(a.addresses, b.addresses)
  assert_false(a == b)
  assert_eq(sources("192.0.2.1@wan\n").addresses, [])
  assert_eq(sources("revision=3:10\n").addresses, [])
}

///|
fn fixture_sample() -> Sample {
  { quality: @ntp.Quality::unsynchronized(), offset_ns: 0L, }
}

///|
async test "retired upstream results cannot reach the clock writer" {
  let selected = sources("revision=1:10\n192.0.2.1@wan\n")
  let applied = Ref(false)
  let accepted = collect(
    selected,
    () => sources("revision=2:10\n192.0.2.1@wan\n"),
    (_, _) => Some(fixture_sample()),
    _ => applied.val = true,
    0L,
  )
  assert_false(accepted)
  assert_false(applied.val)
}

///|
async test "a failed source does not prevent a healthy source or later recovery" {
  let selected = sources("revision=1:10\n192.0.2.1@wan\n192.0.2.2@wan\n")
  let applied = Ref(0)
  let attempted = Ref(0)
  for _ in 0..<2 {
    assert_true(
      collect(
        selected,
        () => selected,
        (source, _) => {
          attempted.val += 1
          if source == "192.0.2.1" {
            fail("temporary network error")
          }
          Some(fixture_sample())
        },
        _ => applied.val += 1,
        0L,
      ),
    )
  }
  assert_eq(attempted.val, 4)
  assert_eq(applied.val, 2)
}

///|
test "cold clock and unconverged slew cannot authorize time service" {
  assert_eq(correction(1797552000000000000L), (false, false))
  assert_eq(correction(-1797552000000000000L), (false, false))
  assert_eq(correction(100000000L), (true, false))
  assert_eq(correction(-100000000L), (true, false))
  assert_eq(correction(500000L), (true, true))
}
