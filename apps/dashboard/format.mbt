///|
fn two(n : UInt64) -> String {
  if n < 10UL {
    "0\{n}"
  } else {
    n.to_string()
  }
}

///|
fn duration(s : UInt64) -> String {
  let days = s / 86400UL
  let h = two(s / 3600UL % 24UL)
  let m = two(s / 60UL % 60UL)
  let seconds = two(s % 60UL)
  let clock = "\{h}:\{m}:\{seconds}"
  if days == 0UL {
    clock
  } else if days == 1UL {
    tr(OneDay(days="1", clock~))
  } else {
    tr(Days(days=days.to_string(), clock~))
  }
}

///|
/// Round once at the display boundary, without scaling the full UInt64.
fn memory(bytes : UInt64) -> String {
  if bytes < 1024UL {
    return "\{bytes} B"
  }
  let (unit, label) = if bytes >= 1073741824UL {
    (1073741824UL, "GiB")
  } else if bytes >= 1048576UL {
    (1048576UL, "MiB")
  } else {
    (1024UL, "KiB")
  }
  let hundredths = bytes / unit * 100UL +
    (bytes % unit * 100UL + unit / 2UL) / unit
  "\{hundredths / 100UL}.\{two(hundredths % 100UL)} \{label}"
}

///|
/// Decimal bit rates are distinct from binary byte totals. Round only
/// after choosing the display unit and keep the unit out of the numeral.
fn bitrate(bps : Double) -> (String, String) {
  let units = ["bit/s", "kbit/s", "Mbit/s", "Gbit/s", "Tbit/s"]
  let mut unit = 0
  let mut value = bps
  // Promote a rounded 1000.00 to 1.00 in the next SI unit.
  while (value * 100.0).round() >= 1000.0 * 100.0 && unit + 1 < units.length() {
    value /= 1000.0
    unit += 1
  }
  let n = (value * 100.0).round().to_uint64()
  let number = if n == 0UL && bps > 0.0 {
    "<0.01"
  } else if unit == 0 && n % 100UL == 0UL {
    (n / 100UL).to_string()
  } else {
    "\{n / 100UL}.\{two(n % 100UL)}"
  }
  (number, units[unit])
}
