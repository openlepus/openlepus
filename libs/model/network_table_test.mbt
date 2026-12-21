///|
test "network table snapshots bind each response to one requested table" {
  let samples : Array[@model.NetworkTableSnapshot] = [
    {
      table: Links,
      rows: [
        Link(index=1, name=Some("lo"), mtu=Some(65536U), flags=1U, mac=None),
      ],
    },
    {
      table: Addresses,
      rows: [
        Address(index=1U, family=10, address=Some("::1"), prefix=128, scope=254),
      ],
    },
    {
      table: Routes,
      rows: [
        Route(
          family=2,
          destination=None,
          prefix=0,
          gateway=Some("192.0.2.1"),
          output=Some(2U),
          table=254U,
          kind=1,
        ),
      ],
    },
    {
      table: Neighbors,
      rows: [
        Neighbor(
          family=2,
          address=Some("192.0.2.2"),
          index=2,
          mac=None,
          state=1,
        ),
      ],
    },
  ]
  for sample in samples {
    let table = sample.table
    assert_eq(@model.NetworkTable::from_target(table.path()), Some(table))
    let body = sample.encode()
    assert_eq(@model.NetworkTableSnapshot::decode(table, body), sample)
    let empty = { ..sample, rows: [], }
    assert_eq(@model.NetworkTableSnapshot::decode(table, empty.encode()), empty)
    let wrong : @model.NetworkTable = if table == Links {
      Addresses
    } else {
      Links
    }
    try @model.NetworkTableSnapshot::decode(wrong, body) catch {
      _ => continue
    } noraise {
      _ => fail("wrong table accepted")
    }
  }
  for
    target in [
      "/api/v1/network", "/api/v1/network/routes?table=all", "/api/v1/network/links/",
    ] {
    assert_eq(@model.NetworkTable::from_target(target), None)
  }
}

///|
test "network snapshots reject malformed, mismatched and oversized rows" {
  let link : @model.NetworkRow = Link(
    index=1,
    name=Some("eth0"),
    mtu=None,
    flags=1U,
    mac=None,
  )
  let bad : Array[@model.NetworkTableSnapshot] = [
    {
      table: Links,
      rows: [
        Link(index=1, name=Some("bad\nname"), mtu=None, flags=1U, mac=None),
      ],
    },
    {
      table: Addresses,
      rows: [
        Address(
          index=1U,
          family=2,
          address=Some("192.0.2.1"),
          prefix=33,
          scope=0,
        ),
      ],
    },
    { table: Neighbors, rows: [link], },
    { table: Links, rows: Array::make(4097, link), },
  ]
  for sample in bad {
    try sample.encode() catch {
      _ => continue
    } noraise {
      _ => fail("invalid table was encoded")
    }
  }
}
