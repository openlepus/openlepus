///|
fn archive_sample() -> @dhcp.Snapshot raise {
  let pool = test_pool()
  let store = @dhcp.Store::new(Lan, 4, guard_second=true).unwrap()
  let engine = @dhcp.Engine::start(store, pool, 100UL).unwrap()
  defer engine.stop()
  {
    ..engine.snapshot().unwrap(),
    leases: [
      {
        address: pool.first,
        chaddr: b"\x02\x00\x00\x00\x00\xab",
        client_id: Some(b"\xff\x00"),
        hostname: Some(b"\x00\n\x80"),
        expires_at: 130UL,
      },
    ],
    conflicts: [{ address: pool.first + 1U, expires_at: 150UL, }],
    holds: [{ address: pool.first + 2U, expires_at: 1300UL, }],
  }
}

///|
fn invalid_archive(data : Bytes, boot : Bytes) -> Bool {
  try {
    // The entire batch is already expired. It must still be validated.
    ignore(decode_archive(data, boot, 10000UL))
    false
  } catch {
    _ => true
  }
}

///|
test "archive rejects truncation, damage and malformed rows even with a matching checksum" {
  let boot = test_volume("").boot
  let sample = archive_sample()
  let data = encode_archive(sample, boot, 100UL)
  for i in 0..<data.length() {
    assert_true(invalid_archive(data[:i].to_owned(), boot))
  }
  assert_true(invalid_archive(data + b"\x00", boot))
  let payload = data[:data.length() - 4]
  // Recalculate checksums after altering each field individually.
  let bad : Array[(Int32, Bytes)] = [
    (7, b"2"), // unknown format
    (14, b"\x00"), // invalid boot UUID
    (24, b"\xff\xff\xff\xff\xff"), // out-of-domain clock
    (32, b"\x10\x01"), // capacity
    (33, b"\x02"), // trailing row
    (33, b"\x04"), // missing row
    (34, b"\x04"), // unknown tag
    (35, b"\x00"), // not a host
    (39, b"\x0e\x11"), // lease longer than 3600 s
    (41, b"\x01"), // multicast MAC
    (47, b"\xff\xff"), // oversized identifier
    (49, b"\xff"), // truncated hostname
    (60, b"\x02\x59"), // quarantine longer than 600 s
  ]
  for (i, replacement) in bad {
    let changed = payload[:i].to_owned() +
      replacement +
      payload[i + replacement.length():].to_owned()
    assert_true(
      invalid_archive(changed + data[payload.length():].to_owned(), boot),
    )
    let checksum = @buffer.Buffer()
    checksum.write_uint_be(@crc32.checksum(changed))
    assert_true(invalid_archive(changed + checksum.to_bytes(), boot))
  }
  let one = sample.leases[0]
  for
    invalid in [
      { ..sample, holds: sample.conflicts, },
      { ..sample, conflicts: [{ address: one.address, expires_at: 140UL, }], },
      { ..sample, leases: [one, { ..one, address: one.address + 3U, }], },
    ] {
    assert_true(invalid_archive(encode_archive(invalid, boot, 100UL), boot))
  }
}

///|
test "two maximum-size generations fit the 24 MiB volume with room for settings" {
  let sample = archive_sample()
  let boot = test_volume("").boot
  let large = {
    ..sample.leases[0],
    hostname: Some(Bytes::make(255, 0xff)),
    client_id: Some(Bytes::make(1472, 0xff)),
  }
  let empty = { ..sample, leases: [], conflicts: [], holds: [], }
  let header = encode_archive(empty, boot, 100UL).length()
  let bytes = encode_archive({ ..empty, leases: [large], }, boot, 100UL)
  let max_row = bytes.length() - header
  assert_eq(header + MAX_ROWS * max_row, MAX_ARCHIVE)
  assert_true(2 * MAX_ARCHIVE < 14 * 1024 * 1024)
  let (store, changed) = decode_archive(bytes, boot, 101UL)
  assert_false(changed)
  let engine = @dhcp.Engine::start(store, sample.pool, 101UL).unwrap()
  assert_eq(engine.snapshot().unwrap().leases, [large])
}

///|
test "disk delay cannot advertise time beyond the recorded ACK" {
  let ack : @dhcp.Reply = { kind: Ack, yiaddr: 1U, lease_seconds: Some(8U), }
  assert_eq(at_delivery(ack, 20UL, 20UL), Some(ack))
  assert_eq(at_delivery(ack, 20UL, 23UL).unwrap().lease_seconds, Some(5U))
  assert_eq(at_delivery(ack, 20UL, 28UL), None)
  assert_eq(at_delivery(ack, 20UL, 19UL), None)
  let inform = { ..ack, yiaddr: 0U, lease_seconds: None, }
  assert_eq(at_delivery(inform, 20UL, 29UL), Some(inform))
}
