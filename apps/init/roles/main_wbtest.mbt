///|
test "both layouts carry the controller and manager arguments into PID 1's immutable launch spec" {
  for layout in [@profile.Separate, Family] {
    for role in [@profile.Network, Manager] {
      let spec = layout.spec(role)
      let child = launch(spec)
      assert_eq(child.executable, spec.executable)
      assert_eq(child.role, Some(role.argument()))
      assert_true(child.no_new_privs)
    }
  }
}
