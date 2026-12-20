///|
fn firmware(verb : Bytes, path : String, writable~ : Bool) -> @routes.Route {
  @routes.rescue(
    verb[:],
    @utf8.encode(path)[:],
    mark=@utf8.encode(@assets.MARK_PATH)[:],
    transfer=@utf8.encode(@assets.TRANSFER_PATH)[:],
    serve_transfer=writable,
  )
}

///|
test "the same requests reach the shared resources or the target's own handler" {
  for
    (path, expected) in [
      ("/", @routes.Route::Home),
      ("/mark.webp", Mark),
      ("/transfer.js", Transfer),
      ("/en", OtherGet),
      ("/events", OtherGet),
      ("/diagnostics.js", OtherGet),
      ("/api/v1/system", OtherGet),
      ("/install", OtherGet),
      ("/missing", OtherGet),
      ("/mark.webp/missing", OtherGet),
      ("/Transfer.js", OtherGet),
    ] {
    assert_eq(@routes.dashboard(Get, path), expected)
    assert_eq(@routes.dashboard(Post, path), Submit)
    assert_eq(@routes.dashboard(Other, path), MethodNotAllowed)
    for writable in [false, true] {
      let read : @routes.Route = if !writable && expected == Transfer {
        OtherGet
      } else {
        expected
      }
      assert_eq(firmware(b"GET", path, writable~), read)
      assert_eq(firmware(b"POST", path, writable~), Submit)
      for verb in [b"get", b"post", b"PUT", b"HEAD"] {
        assert_eq(firmware(verb, path, writable~), MethodNotAllowed)
      }
    }
  }
}

///|
test "Linux keeps the query while Rescue passes only the parsed read path" {
  for
    (path, expected) in [
      ("/", @routes.Route::Home),
      ("/mark.webp", Mark),
      ("/transfer.js", Transfer),
    ] {
    let target = path + "?v=1"
    assert_eq(@routes.dashboard(Get, target), OtherGet)
    assert_eq(firmware(b"GET", path, writable=true), expected)
    assert_eq(firmware(b"GET", target, writable=true), OtherGet)
  }
}
