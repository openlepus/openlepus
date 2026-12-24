///|
fn report(path : String, rows : Json) -> String raise {
  @shared.forwarding_summary(path, @json.from_json(rows), path)
}

///|
async test "forwarding can precede the checkpoint even when the HTTPS branch finishes last" {
  let out = report("Direct EFI", [
    [
      "cold",
      {
        "slot": 10,
        "archive-verified": 45,
        "handoff": 50,
        "ports": 130,
        "settings": 115,
        "wan": 145,
        "route": 150,
        "lan": 140,
        "policy": 148,
        "forwarding-enabled": 151,
        "forwarded": 155,
        "dhcp-dns": 152,
        "https": 183,
        "routing": 190,
      },
    ],
    [
      "warm",
      {
        "slot": 20,
        "archive-verified": 62,
        "handoff": 65,
        "forwarding-enabled": 130,
        "routing": 144,
        "forwarded": 155,
      },
    ],
  ])
  contains_all(out, [
    "| slot | start | 10 | 10 | 20 | 20 |", "| handoff | archive-verified | 50 | 5 | 65 | 3 |",
    "| wan | ports, settings | 145 | 15 | — | — |", "| forwarded | forwarding-enabled | 155 | 4 | 155 | 25 |",
    "| routing | forwarding-enabled, dhcp-dns, https | 190 | 7 | 144 | — |",
  ])
  assert_false(out.contains("p95"))
}

///|
async test "missing or reversed milestones leave a gap while a measured zero is retained" {
  let out = report("Linux", [
    [
      "cold",
      {
        "linux": 50,
        "pid1": 120,
        "owner": 120,
        "forwarding-enabled": 150,
        "forwarded": 149,
      },
    ],
  ])
  contains_all(out, [
    "| linux | start | 50 | 50 | — | — |", "| owner | pid1 | 120 | 0 | — | — |",
    "| forwarded | forwarding-enabled | 149 | — | — | — |",
  ])
}

///|
async test "nearest ranks use per-boot intervals and report partial sample sizes" {
  let out = report("EFI", [
    ["cold", { "forwarding-enabled": 100, "forwarded": 150 }],
    ["cold", { "forwarding-enabled": 190, "forwarded": 191, "slot": 20 }],
    ["cold", { "forwarding-enabled": 230, "forwarded": 240, "slot": 30 }],
  ])
  contains_all(out, [
    "Cold starts (n=3)", "nearest-rank p50 / p95", "| forwarded | forwarding-enabled | 191 / 240 | 10 / 50 | — | — |",
    "| slot | start | 20 / 30 (2/3) | 20 / 30 (2/3) | — | — |",
  ])
}

///|
async test "the twentieth sample separates p95 from the maximum" {
  let rows : Array[Json] = []
  for i in 0..<20 {
    rows.push(["warm", { "slot": num(20 - i) }])
  }
  assert_true(
    report("Direct EFI", Json::array(rows)).contains(
      "| slot | start | — | — | 10 / 19 | 10 / 19 |",
    ),
  )
}
