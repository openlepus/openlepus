///|
test "only the IPv4 table requested on this transaction can establish presence or absence" {
  let request = table_request("router", 42U)
  let bytes = @wire.encode(request)
  assert_eq(
    bytes, b"\x20\x00\x00\x00\x01\x0a\x01\x00\x2a\x00\x00\x00\x00\x00\x00\x00\x02\x00\x00\x00\x0b\x00\x01\x00router\x00\x00",
  )
  let header : @wire.Header = {
    kind: 0x0a00,
    flags: 0,
    sequence: 42U,
    port: 123U,
  }
  let name = request.payload[4:].to_owned()
  let data = b"\x02\x00\x04\x09" + name
  let installed = @wire.encode({ header, payload: data, })
  let error = { ..header, kind: 2, }
  let missing = b"\xfe\xff\xff\xff"
  assert_true(table_present(request, installed))
  assert_false(
    table_present(
      request,
      @wire.encode({ header: error, payload: missing + bytes, }),
    ),
  )
  let similar = table_request("router2", 42U)
  for
    invalid in [
      installed[:installed.length() - 1].to_owned(),
      installed + installed,
      @wire.encode({ header: { ..header, sequence: 43U, }, payload: data, }),
      @wire.encode({ header: { ..header, flags: 2, }, payload: data, }),
      @wire.encode({ header, payload: similar.payload, }),
      @wire.encode({ header, payload: data + name, }),
      @wire.encode({ header, payload: b"\x0a\x00\x00\x00" + name, }),
      @wire.encode({ header: error, payload: missing + @wire.encode(similar), }),
      @wire.encode({ header: error, payload: missing, }),
      @wire.encode({ header: error, payload: b"\xff\xff\xff\xff" + bytes, }),
    ] {
    let value = Some(table_present(request, invalid)) catch { _ => None }
    assert_true(value is None)
  }
}
