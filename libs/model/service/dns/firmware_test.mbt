///|
/// The EFI probe builds this same file as a library source. Keep these
/// transactions independent of sockets, timers and the host test runner.
fn offline_dns() -> Int32 {
  let name = b"\x06rescue\x04test\x00"
  let head = b"\x12\x34\x01\x00\x00\x01\x00\x00\x00\x00\x00\x00"
  let a = name + b"\x00\x01\x00\x01"
  let aaaa = name + b"\x00\x1c\x00\x01"
  let unknown = name + b"\xff\x00\x00\x01"
  let parent = b"\x04test\x00\x00\x01\x00\x01"
  let missing = b"\x07missing\x04test\x00\x00\x01\x00\x01"
  let ip = @dns.Record::new("Rescue.test.", A(0x0a00020fU)).unwrap()
  // Check the entire header, including RD echoed and RA clear.
  guard @dns.local_reply((head + a)[:], [ip], tcp=false) ==
    Some(
      b"\x12\x34\x85\x00\x00\x01\x00\x01\x00\x00\x00\x00" +
      a +
      b"\xc0\x0c\x00\x01\x00\x01\x00\x00\x00\x00\x00\x04\x0a\x00\x02\x0f",
    ) else {
    return 1
  }
  for question in [aaaa, unknown, parent] {
    guard @dns.local_reply((head + question)[:], [ip], tcp=true) ==
      Some(b"\x12\x34\x85\x00\x00\x01\x00\x00\x00\x00\x00\x00" + question) else {
      return 2
    }
  }
  guard @dns.local_reply((head + missing)[:], [ip], tcp=false) ==
    Some(b"\x12\x34\x85\x03\x00\x01\x00\x00\x00\x00\x00\x00" + missing) else {
    return 3
  }
  let two = b"\x12\x34\x01\x00\x00\x02\x00\x00\x00\x00\x00\x00" + a + aaaa
  guard @dns.local_reply(two[:], [ip], tcp=false) is Some(error) &&
    error == b"\x12\x34\x81\x01\x00\x00\x00\x00\x00\x00\x00\x00" else {
    return 4
  }
  // An entire TXT RRset fits only on the TCP path.
  let txt = name + b"\x00\x10\x00\x01"
  let records = [
    @dns.Record::new("rescue.test", Txt(Bytes::make(255, 65))).unwrap(),
    @dns.Record::new("rescue.test", Txt(Bytes::make(255, 66))).unwrap(),
  ]
  guard @dns.local_reply((head + txt)[:], records, tcp=false) ==
    Some(b"\x12\x34\x87\x00\x00\x01\x00\x00\x00\x00\x00\x00" + txt) &&
    @dns.local_reply((head + txt)[:], records, tcp=true) is Some(full) &&
    full.has_prefix(b"\x12\x34\x85\x00\x00\x01\x00\x02\x00\x00\x00\x00" + txt) &&
    full.length() == head.length() + txt.length() + 2 * (12 + 256) else {
    return 5
  }
  let outside = b"\x07outside\x07example\x00\x00\x01\x00\x01"
  guard @dns.local_reply((head + outside)[:], [ip], tcp=false) is Some(refusal) &&
    refusal == b"\x12\x34\x81\x05\x00\x01\x00\x00\x00\x00\x00\x00" + outside &&
    @dns.local_reply(refusal[:], [ip], tcp=false) is None else {
    return 6
  }
  0
}

///|
test "offline DNS uses the same wire cases as the EFI probe" {
  assert_eq(offline_dns(), 0)
}
