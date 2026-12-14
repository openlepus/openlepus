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
    tr("one_day", params={ "days": "1", "clock": clock })
  } else {
    tr("days", params={ "days": days.to_string(), "clock": clock })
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
