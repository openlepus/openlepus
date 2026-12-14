///|
test "the dashboard and service use the versioned system route" {
  assert_eq(@model.SYSTEM_PATH, "/api/v1/system")
}
