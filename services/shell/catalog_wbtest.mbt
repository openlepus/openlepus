///|
async test "a shell catalog is selected once and retains its own commands" {
  let selected : Ref[Catalog?] = Ref(None)
  assert_true(install_catalog(selected, () => ["first"], (_, _) => Some(7)))
  assert_false(install_catalog(selected, () => ["second"], (_, _) => Some(8)))
  guard selected.val is Some(catalog) else { fail("missing catalog") }
  assert_eq((catalog.names)(), ["first"])
  assert_eq((catalog.dispatch)("first", []), Some(7))
}
