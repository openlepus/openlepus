///|
test "only the lab combines uplink, downstream services and forwarding" {
  for guest in [true, false] {
    for profile in [-1, 0, 1, 2, 3] {
      for link in [0, 1, 2, 3] {
        let allowed = match (profile, guest, link) {
          (0, _, 2) => [68]
          (1, false, 1) => [53, 67, 5353]
          (1, true, 1) => [53, 67]
          (2, true, 1) => [0, 53, 67]
          (2, true, 2) => [0, 68]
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
