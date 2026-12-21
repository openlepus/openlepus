///|
test "installed release labels match the image signing contract" {
  for label in ["0.0.1", "test-2", "release_1.2", "A".repeat(40)] {
    assert_eq(release_label(label + "\n"), Some(label))
  }
  for
    invalid in [
      "",
      " ",
      "A".repeat(41),
      "release\nother",
      "0.0.1\u001b[31m",
      "version/1",
    ] {
    assert_eq(release_label(invalid), None)
  }
}
