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
fn fixture_sample() -> Sample {
  { quality: @ntp.Quality::unsynchronized(), offset_ns: 0L, }
}

///|
async test "retired upstream results cannot reach the clock writer" {
  let selected = @router.TimeSources::{
    revision: 1UL,
    addresses: ["192.0.2.1"],
  }
  let applied = Ref(false)
  let accepted = collect(
    selected,
    () => @router.TimeSources::{ revision: 2UL, addresses: ["192.0.2.1"], },
    (_, _) => Some(fixture_sample()),
    _ => applied.val = true,
    0L,
  )
  assert_false(accepted)
  assert_false(applied.val)
}

///|
async test "a failed source does not prevent a healthy source or later recovery" {
  let selected = @router.TimeSources::{
    revision: 1UL,
    addresses: ["192.0.2.1", "192.0.2.2"],
  }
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

///|
extern "C" fn duplicate_channel(fd : Int32) -> Int32 = "dup"

///|
async test "clock supervisor receives the worker PID and exact installed revision" {
  guard @roles.Inbox::channel() is Some(peer) else {
    fail("missing socketpair")
  }
  defer peer.close()
  let source = duplicate_channel(peer.fd())
  let target = duplicate_channel(peer.sender())
  guard source >= 0 && target >= 0 else { fail("missing clock channel") }
  let supervisor = @raw_fd.RawFd(descriptor(source))
  defer supervisor.close()
  let worker = @raw_fd.RawFd(descriptor(target))
  defer worker.close()
  @async.with_timeout(2000, () => {
    @async.with_task_group(group => {
      let started = Ref(false)
      let retired = Ref(false)
      group.spawn_bg(no_wait=true, () => {
        SourceChannel::Supervisor(worker).follow(None, query=(ip, _) => {
          assert_eq(ip, "192.0.2.1")
          started.val = true
          defer {
            retired.val = true
          }
          @async.sleep(5000)
          None
        })
      })
      for i in 1..<=2 {
        let sources : @router.TimeSources = {
          revision: i.to_uint64(),
          addresses: if i == 1 {
            ["192.0.2.1", "192.0.2.2"]
          } else {
            []
          },
        }
        let packet = sources.encode()
        assert_eq(supervisor.write_once(packet[:]), packet.length())
        let expected = sources.installed(@linux.process_id())
        let reply = FixedArray::make(expected.length() + 1, b'\x00')
        let n = supervisor.read_into_once(reply.mut_view())
        assert_eq(Bytes::from_array(reply[:n].to_owned()), expected)
        if i == 1 {
          while !started.val {
            @async.pause()
          }
        } else {
          assert_true(retired.val)
        }
      }
    })
    let channel = SourceChannel::Supervisor(worker)
    let frame = @router.TimeSources::{
      revision: 3UL,
      addresses: ["192.0.2.1"],
    }.encode()
    for invalid in [frame[:16].to_owned(), frame + b"\x00"] {
      assert_eq(supervisor.write_once(invalid[:]), invalid.length())
      let rejected = try {
        ignore(channel.receive())
        false
      } catch {
        err if @async.is_being_cancelled() => raise err
        _ => true
      }
      assert_true(rejected)
    }
  })
}
