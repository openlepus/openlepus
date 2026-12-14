///|
/// The architecture example is shared verbatim by both test targets.
let fixture =
  #|{
  #|  "hostname": "openlepus-demo",
  #|  "uptime_seconds": "125",
  #|  "memory_total_bytes": "8589934592",
  #|  "memory_available_bytes": "6442450944"
  #|}

///|
test "the example decodes and re-encodes with the same JSON types" {
  let sample = @model.decode(fixture)
  assert_eq(sample.hostname, "openlepus-demo")
  assert_eq(sample.uptime_seconds, 125UL)
  assert_eq(sample.memory_total_bytes, 8589934592UL)
  assert_eq(sample.memory_available_bytes, 6442450944UL)
  assert_true(@json.parse(sample.encode()) == @json.parse(fixture))
}

///|
fn reject(text : String) -> Unit raise {
  try @model.decode(text) catch {
    _ => ()
  } noraise {
    _ => fail("accepted bad sample: \{text}")
  }
}

///|
test "require all four strings, accept additional fields" {
  reject("{")
  reject("[]")
  reject(fixture.replace(old="\"openlepus-demo\"", new="null"))
  reject(fixture.replace(old="openlepus-demo", new=" "))
  for
    key in [
      "hostname", "uptime_seconds", "memory_total_bytes", "memory_available_bytes",
    ] {
    reject(fixture.replace(old=key, new="renamed"))
  }
  for value in ["125", "8589934592", "6442450944"] {
    reject(fixture.replace(old="\"\{value}\"", new=value))
  }
  let extra = fixture.replace(old="{", new="{\"future\":{\"ok\":true},")
  assert_eq(@model.decode(extra).encode(), @model.decode(fixture).encode())
}

///|
test "require nonempty decimal ASCII and checked UInt64 conversion" {
  for
    invalid in [
      "", "0x10", "1_0", "0b11", "-1", "+1", "1.0", "1e2", " 1", "１", "18446744073709551616",
    ] {
    reject(fixture.replace(old="125", new=invalid))
  }
  let max = "18446744073709551615"
  let text = fixture
    .replace(old="125", new="0000125")
    .replace(old="8589934592", new=max)
  let sample = @model.decode(text)
  assert_eq(sample.uptime_seconds, 125UL)
  assert_eq(sample.memory_total_bytes, 18446744073709551615UL)
  assert_true(
    @json.parse(sample.encode())
    is { "memory_total_bytes": "18446744073709551615", .. },
  )
}

///|
test "invalid memory readings cannot cross the wire in either direction" {
  reject(fixture.replace(old="8589934592", new="6442450943"))
  let sample = @model.decode(fixture)
  let invalid = { ..sample, memory_total_bytes: 0UL, }
  try invalid.encode() catch {
    _ => ()
  } noraise {
    _ => fail("encoded available memory above total")
  }
}

///|
test "hostnames are JSON escaped, equal memory and zero uptime are valid" {
  let sample : @model.SystemStatus = {
    hostname: "客厅\"demo",
    uptime_seconds: 0UL,
    memory_total_bytes: 1UL,
    memory_available_bytes: 1UL,
  }
  let decoded = @model.decode(sample.encode())
  assert_eq(decoded.hostname, sample.hostname)
  assert_eq(decoded.uptime_seconds, 0UL)
  assert_eq(decoded.memory_available_bytes, decoded.memory_total_bytes)
  reject(fixture.replace(old="{", new="{\"uptime_seconds\":\"12\","))
}
