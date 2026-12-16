///|
test "all layouts carry the role arguments into PID 1's immutable launch spec" {
  for
    layout in [
      @profile.Separate,
      Family,
      Single,
      SeparateInit,
      FamilyInit,
      SingleInit,
    ] {
    for role in [@profile.Network, Manager, Dhcp, Dns] {
      let spec = layout.spec(role)
      let child = launch(spec)
      assert_eq(child.executable, spec.executable)
      assert_eq(child.role, Some(role.argument()))
      assert_true(child.no_new_privs)
    }
  }
}
