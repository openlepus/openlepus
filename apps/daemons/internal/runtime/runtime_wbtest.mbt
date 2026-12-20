///|
test "only the selected provider can enter its own Linux worker" {
  for
    (profile, dhcp, dns) in [
      (Some("native"), true, true),
      (Some("dhcp"), true, false),
      (Some("dns"), false, true),
      (Some("combined"), false, false),
      (Some("split"), false, false),
      (Some("dhcpd"), false, false),
      (Some("dnsd"), false, false),
      (None, false, false),
    ] {
    assert_eq(enabled(Dhcp, profile), dhcp)
    assert_eq(enabled(Dns, profile), dns)
  }
}
