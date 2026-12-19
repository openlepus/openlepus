///|
async test "read-only kernel link dump includes loopback" {
  let events = @netlink.dump(@route.Links, 1729U)
  assert_true(
    events
    .iter()
    .any(event => {
      match event {
        @route.LinkChanged(link, deleted=false) => link.name == Some("lo")
        _ => false
      }
    }),
  )
}
