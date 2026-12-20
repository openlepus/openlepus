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

///|
test "providers require a boot context matching the image layout" {
  for layout in [None, Some(@roles.Layout::Board), Some(Single)] {
    assert_true(provider_context(layout, None, None, None))
    assert_false(provider_context(layout, Some("A"), None, Some("0")))
    assert_false(provider_context(layout, None, Some("uboot"), None))
  }
  let installed = Some(@roles.Layout::Installed)
  assert_false(provider_context(installed, None, None, None))
  for slot in ["A", "B"] {
    for medium in [None, Some("uboot")] {
      for trial in ["0", "1"] {
        assert_true(
          provider_context(installed, Some(slot), medium, Some(trial)),
        )
      }
    }
  }
  assert_true(provider_context(installed, Some("R"), None, Some("0")))
  assert_false(provider_context(installed, Some("R"), None, Some("1")))
  assert_false(provider_context(installed, Some("R"), Some("uboot"), Some("0")))
  assert_false(provider_context(installed, Some("A"), Some("efi"), Some("1")))
  assert_false(provider_context(installed, Some("A"), None, None))
}
