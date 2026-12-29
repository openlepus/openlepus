///|
test "only router trials combine uplink, downstream services and forwarding" {
  for guest in [true, false] {
    for profile in [-1, 0, 1, 2, 3, 4] {
      for link in [0, 1, 2, 3] {
        let allowed = match (profile, guest, link) {
          (0, false, 2) => [68, 5353]
          (0, true, 2) => [68]
          (1, false, 1) => [53, 67, 5353]
          (1, true, 1) => [53, 67]
          (2, true, 1) => [0, 53, 67]
          (2, true, 2) => [0, 68]
          (3, false, 1) => [0, 53, 67]
          (3, false, 2) => [0, 68, 5353]
          _ => []
        }
        for port in [-1, 0, 53, 67, 68, 80, 5353] {
          assert_eq(
            @plug.permits(profile, guest, link, port),
            allowed.contains(port),
          )
        }
      }
    }
  }
}

///|
test "station discovery needs an address and a local unicast peer" {
  let station = 0xc0000201U
  let mask = 0xffffff00U
  let peer = 0xc0000202U
  assert_true(@plug.station_peer(peer, station, mask))
  assert_false(@plug.station_peer(peer, 0U, mask))
  assert_false(@plug.station_peer(peer, station, 0U))
  for src in [station, 0xc0000302U, 0xc0000200U, 0xc00002ffU, 0xe00000fbU] {
    assert_false(@plug.station_peer(src, station, mask))
  }
}

///|
test "stop an overlapping upstream including wider and narrower prefixes" {
  assert_false(@plug.hotspot_overlap(0U, 0U))
  assert_false(@plug.hotspot_overlap(0xc0000301U, 0xffffff00U))
  assert_true(@plug.hotspot_overlap(0xc0000301U, 0xfffffe00U))
  assert_true(@plug.hotspot_overlap(0xc0000281U, 0xffffff80U))
}
