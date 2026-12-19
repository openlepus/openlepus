///|
extern "C" fn descriptor_flags(fd : Int32, command : Int32) -> Int32 = "fcntl"

///|
async test "cancellation closes the owned descriptor" {
  let mut fd = -1
  let cancelled = try {
    @async.with_timeout(20, () => {
      dump_with(@route.Links, 42U, (socket, _, _, _) => {
        fd = socket
        -11
      })
      |> ignore
    })
    false
  } catch {
    _ => true
  }
  assert_true(cancelled)
  assert_true(fd >= 0)
  assert_eq(descriptor_flags(fd, 1), -1)
}
