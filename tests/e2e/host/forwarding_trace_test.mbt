///|
async test "only a fresh client recovery proves forwarding, independently of service startup" {
  let seen = forwarding([
    ["client", "forwarding down 1", 50],
    ["begin", "cold", 100],
    ["client", "init: ready pid=1", 105],
    ["router", "init: ready pid=1", 130],
    ["router", "startup forwarding-enabled", 200],
    ["router", "startup forwarded", 201],
    ["upstream", "forwarding up 2", 202],
    ["client", "forwarding up 1", 203],
    ["client", "probe source=192.0.2.2", 204],
    ["snapshot"],
    ["client", "forwarding up 3", 209],
    ["snapshot"],
    ["client", "forwarding down 5", 214],
    ["snapshot"],
    ["client", "forwarding up 7", 235],
    ["snapshot"],
    ["router", "routing ready wan=eth1 lan=eth0", 260],
  ])
  assert_true(
    seen
    is [
      [
        [false, ["pid1", 30], ["forwarding-enabled", 100]],
        [true, ..],
        [false, ..],
        [true, ..],
      ],
      [
        [
          ["pid1", 30],
          ["forwarding-enabled", 100],
          ["forwarded", 109],
          ["routing", 160],
        ],
      ],
    ],
  )
}

///|
async test "reboot needs a new loss and a newer reply after the new init" {
  let seen = forwarding([
    ["client", "forwarding down 1", 0],
    ["begin", "cold", 5],
    ["router", "init: ready pid=1", 10],
    ["client", "forwarding up 25", 100],
    ["begin", "warm", 200],
    ["client", "forwarding down 26", 202],
    ["client", "forwarding up 27", 205],
    ["router", "init: ready pid=1", 250],
    ["client", "forwarding up 28", 251],
    ["client", "forwarding down 29", 259],
    ["client", "forwarding up 25", 261],
    ["router", "routing ready wan=eth1 lan=eth0", 270],
    ["snapshot"],
    ["client", "forwarding up 30", 280],
  ])
  assert_true(
    seen
    is [
      [[false, ["pid1", 50], ["routing", 70]]],
      [
        [["pid1", 5], ["forwarded", 95]],
        [["pid1", 50], ["routing", 70], ["forwarded", 80]],
      ],
    ],
  )
}

///|
async test "the three paths require only the firmware milestones they can observe" {
  for
    (path, lines) in [
      ("Direct Linux", []),
      ("EFI", ["selected slot A", "kernel read", "Linux EFI stub"]),
      (
        "Direct EFI",
        [
          "checking slot A trial=0", "kernel read", "kernel verified", "archive read",
          "archive verified", "start slot A trial=0",
        ],
      ),
    ] {
    let events : Array[Json] = [["begin", "cold", 0]]
    for i, line in lines {
      events.push(["router", s("OpenLepus EFI: " + line), num(i)])
    }
    events.push([
      "router",
      "Booting Linux on physical CPU 0",
      num(lines.length()),
    ])
    guard forwarding(Json::array(events)) is [_, [Array(times)]] else {
      fail("missing boot")
    }
    let stages : Array[Array[String]] = @json.from_json(
      @json.parse(@shared.stage_list(path)),
    )
    let names = stages.map(stage => s(stage[0]))
    assert_eq(times.length(), lines.length() + 1)
    for i, mark in times {
      assert_eq(mark, [names[i], num(i)])
    }
    assert_eq(names[lines.length()], "linux")
  }
}

///|
fn forwarding(data : Json) -> Json raise {
  let t = @shared.new_forwarding()
  let snapshots = []
  let boots = []
  let mut times : Array[Json] = []
  guard data is Array(events) else { fail("bad trace") }
  for event in events {
    match event {
      ["begin", String(phase), Number(at, ..)] => {
        @shared.begin_boot(t, phase, at)
        times = []
        boots.push(Json::array(times))
      }
      ["snapshot"] =>
        snapshots.push(
          Json::array([Json::boolean(@shared.connected(t)), ..times]),
        )
      [String(role), String(line), Number(at, ..)] => {
        let mark = @shared.observe(t, role, line, at)
        if mark != "" {
          times.push(@json.parse(mark))
        }
      }
      _ => fail("bad event")
    }
  }
  [Json::array(snapshots), Json::array(boots)]
}
