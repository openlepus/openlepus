///|
fn[T] error_of(f : () -> T raise MetricError) -> MetricError raise {
  try f() catch {
    err => err
  } noraise {
    _ => fail("invalid metric was accepted")
  }
}

///|
test "reordered procfs fields, unrelated lines and a large memory value" {
  let sample = parse(
    "openlepus-demo\n", "125.99 333.01\n", "MemAvailable:  6291456 kB\nMemFree: 42 kB\nHugePages_Total: 0\nMemTotal:\t8388608 kB\n",
  )
  assert_eq(sample.hostname, "openlepus-demo")
  assert_eq(sample.uptime_seconds, 125UL)
  assert_eq(sample.memory_total_bytes, 8589934592UL)
  assert_eq(sample.memory_available_bytes, 6442450944UL)
}

///|
test "missing fields and conflicting samples are reported by name" {
  assert_true(error_of(() => parse("\n", "1", "")) is Missing("hostname"))
  assert_true(error_of(() => parse("demo", "", "")) is Missing("uptime"))
  assert_true(
    error_of(() => parse("demo", "1", "MemAvailable: 0 kB"))
    is Missing("MemTotal"),
  )
  assert_true(
    error_of(() => parse("demo", "1", "MemTotal: 1 kB"))
    is Missing("MemAvailable"),
  )
  assert_true(
    error_of(() => parse("demo", "1", "MemTotal: 1 kB\nMemAvailable: 2 kB"))
    is Invalid("MemAvailable"),
  )
  assert_true(
    error_of(() => parse("demo", "1", "MemTotal: 1 kB\nMemTotal: 1 kB"))
    is Invalid("MemTotal"),
  )
}

///|
test "uptime is read as decimal digits without floating point rounding" {
  assert_eq(parse_uptime("0.01 0.04"), 0UL)
  assert_eq(parse_uptime("18446744073709551615.99 0.00"), @uint64.MAX_VALUE)
  assert_true(
    error_of(() => parse_uptime("18446744073709551616.00"))
    is Overflow("uptime"),
  )
  for bad in ["-1.0", "1.", ".1", "3.xx", "2.0.1", "1e5", "1_0", "0x10"] {
    assert_true(error_of(() => parse_uptime(bad)) is Invalid("uptime"))
  }
}

///|
test "memory counters require unsigned decimal KiB and checked multiplication" {
  assert_eq(parse_bytes("MemAvailable", "0 kB"), 0UL)
  assert_eq(
    parse_bytes("MemTotal", "18014398509481983 kB"),
    18446744073709550592UL,
  )
  for too_big in ["18014398509481984 kB", "18446744073709551616 kB"] {
    assert_true(
      error_of(() => parse_bytes("MemTotal", too_big)) is Overflow("MemTotal"),
    )
  }
  for
    bad in [
      "-1 kB", "1_0 kB", "0x10 kB", "1 MiB", "1kB", "1 kB more", "1", "kB",
    ] {
    assert_true(
      error_of(() => parse_bytes("MemTotal", bad)) is Invalid("MemTotal"),
    )
  }
}

///|
async test "zero-size procfs entries yield real host metrics" {
  assert_eq(@fs.file_size("/proc/uptime"), 0L)
  let before = uptime_seconds()
  let sample = collect()
  let after = uptime_seconds()
  // Keep machine-specific values out of assertion output.
  assert_true(sample.uptime_seconds >= before && sample.uptime_seconds <= after)
  assert_true(
    sample.hostname ==
    @fs.read_text("/proc/sys/kernel/hostname").trim_end(chars="\n").to_owned(),
  )
  let meminfo = @fs.read_text("/proc/meminfo")
  guard meminfo.after("MemTotal:") is Some(rest) else {
    fail("missing MemTotal")
  }
  guard rest.before("kB") is Some(kib) else { fail("missing kB") }
  assert_true(
    sample.memory_total_bytes == @string.parse_uint64(kib.trim()) * 1024UL,
  )
  assert_true(sample.memory_available_bytes <= sample.memory_total_bytes)
}

///|
test "device counter clock uses the kernel's fractional uptime" {
  assert_eq(boot_ms("12.34 20.01\n"), 12340UL)
  assert_eq(boot_ms("0.01 20.01"), 10UL)
  for bad in ["0.1", "2e1", "0.34.0", "0.0_1"] {
    assert_true(error_of(() => boot_ms(bad)) is Invalid("uptime"))
  }
  assert_true(
    error_of(() => boot_ms("18446744073709551.62")) is Overflow("uptime"),
  )
}
