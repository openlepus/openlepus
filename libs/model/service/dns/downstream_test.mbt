///|
test "a name-wide NXDOMAIN hit restores the new ID, case, type and client flags" {
  let q = local_ask(local_packet(recovery_name, 28, flags=b"\x01\x10"))
  let old = b"\xde\xad\x80\x83\x00\x01\x00\x00\x00\x00\x00\x00" +
    q.name +
    b"\x00\x01\x00\x01"
  let reply = q.downstream(old, tcp=false)
  assert_eq(reply, b"\x12\x34\x81\x93" + q.packet[4:].to_owned())
  assert_eq(old[0], 0xde)
  assert_eq(old[old.length() - 3], 1)
}

///|
test "EDNS cache hits restore one OPT and live responses keep one OPT" {
  let ordinary = local_ask(local_packet(recovery_name, 1))
  let extended = local_ask(local_packet(recovery_name, 1, extra=local_opt))
  let item = @dns.Record::new("rescue.test", A(0xc0000201U)).unwrap()
  let cached = ordinary.answer_local([item], tcp=true).unwrap()
  let live = extended.answer_local([item], tcp=true).unwrap()
  assert_eq(extended.downstream(cached, tcp=false), live)
  assert_eq(extended.downstream(live, tcp=false, has_opt=true), live)
  assert_eq(
    ordinary.downstream(live, tcp=true, has_opt=true),
    ordinary.error(2),
  )
  assert_eq(extended.downstream(b"", tcp=false), extended.error(2))
}

///|
test "forwarded UDP truncation preserves the question and fresh OPT" {
  let rows = [
    @dns.Record::new("rescue.test", Txt(Bytes::make(255, 65))).unwrap(),
    @dns.Record::new("rescue.test", Txt(Bytes::make(255, 66))).unwrap(),
  ]
  let low = b"\x00\x00\x29\x02\x00\x00\x00\x80\x00\x00\x00"
  let request = local_ask(local_packet(recovery_name, 16, extra=low))
  let full = request.answer_local(rows[:], tcp=true, recursive=true).unwrap()
  let renamed = b"\x00\x99" + full[2:].to_owned()
  let truncated = request.downstream(renamed, tcp=false, has_opt=true)
  assert_eq(
    truncated,
    request.answer_local(rows[:], tcp=false, recursive=true).unwrap(),
  )
  assert_eq(request.downstream(renamed, tcp=true, has_opt=true), full)
}
