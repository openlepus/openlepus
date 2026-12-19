///|
async test "generated shell entries respect the selected profile" {
  assert_eq(@production.dispatch("lsh", [], (_, _) => false), None)
  assert_eq(@production.dispatch("-lsh", [], (_, _) => false), None)
  assert_eq(
    @maintenance.dispatch("lsh", ["--invalid"], (_, _) => false),
    Some(2),
  )
  assert_eq(
    @maintenance.dispatch("-lsh", ["--invalid"], (_, _) => false),
    Some(2),
  )
  assert_eq(@maintenance.dispatch("unknown", [], (_, _) => false), None)
}
