///|
test "resolve only one live matching interface" {
  let link = @route.decode(@scenarios.link())
  let deleted = @route.decode(@scenarios.link(deleted=true))
  assert_eq(find_interface([link, deleted], "demo0"), 7)
  assert_true(link_is_up([link], "demo0", 7))
  assert_false(link_is_up([link], "demo0", 8))
  assert_false(link_is_up([link], "other", 7))
  for entries in [[], [deleted], [link, link]] {
    assert_true(
      try {
        find_interface(entries, "demo0") |> ignore
        false
      } catch {
        _ => true
      },
    )
  }
}

///|
test "verify the expected host, prefix and interface" {
  let address = @route.decode(@scenarios.address())
  let port : @model.IPv4Interface = { address: "192.0.2.7", prefix: 24, }
  assert_true(address_present([address], 7, port))
  assert_false(address_present([address], 8, port))
  assert_false(address_present([address], 7, { ..port, prefix: 25, }))
  assert_false(address_present([address], 7, { ..port, address: "192.0.2.8", }))
}
