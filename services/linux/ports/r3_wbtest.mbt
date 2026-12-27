///|
test "an image can move the uplink, omit jacks and keep an explicit gateway" {
  let alternate : Assignment = {
    uplink: Lan4,
    members: [Lan3, Lan2],
    gateway: Lan2,
    bridge: "br-home",
  }
  let result = alternate.resolve()
  assert_eq(result.wan, "lan3")
  assert_eq(result.members, ["lan2", "lan1"])
  assert_eq(result.gateway, "lan1")
  assert_eq(result.bridge, "br-home")
  assert_eq(
    { ..alternate, members: [Lan2, Lan3], }.resolve().gateway,
    result.gateway,
  )
}

///|
test "refuse ambiguous roles, non-member identities and unsafe interface names" {
  for
    policy in [
      { ..image, uplink: Lan1, },
      { ..image, members: [], },
      { ..image, members: [Lan1, Lan1], },
      { ..image, members: [Lan2], },
      { ..image, bridge: "lan0", },
      { ..image, bridge: "br-", },
      { ..image, bridge: "br-1234567890123", },
      { ..image, bridge: "br-\"", },
    ] {
    assert_true((Some(policy.resolve()) catch { _ => None }) is None)
  }
}
