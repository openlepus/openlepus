///|
test "only a complete owner handoff can clear or replace reservations" {
  assert_eq(reservations(Some("[]")), [])
  let entries : Array[@model.AddressReservation] = [
    { mac: "02:00:00:00:00:AB", address: "10.42.0.100", },
  ]
  assert_eq(reservations(Some(@json.to_json(entries).stringify())), [
    { chaddr: b"\x02\x00\x00\x00\x00\xab", address: 0x0a2a0064U, },
  ])
  for
    invalid in [
      None,
      Some(""),
      Some("null"),
      Some("[{}]"),
      Some("[{\"mac\":\"ab\",\"address\":\"10.42.0.100\"}]"),
      Some(@json.to_json(Array::make(33, entries[0])).stringify()),
    ] {
    try reservations(invalid) catch {
      _ => ()
    } noraise {
      _ => fail("invalid DHCP handoff accepted")
    }
  }
}
