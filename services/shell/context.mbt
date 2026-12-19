///|
#borrow(path, out)
extern "C" fn read_context(
  path : Bytes,
  out : Bytes,
  capacity : Int32,
) -> Int32 = "openlepus_diagnostic_read"

///|
/// This file contains public observation context only, never authentication.
fn load_context() -> Unit raise {
  let bytes = Bytes::make(2049, 0)
  let size = read_context(
    b"/run/lepus-console-context\x00",
    bytes,
    bytes.length(),
  )
  if size < 0 {
    return
  }
  guard size <= 2048 else { fail("invalid maintenance context") }
  let pairs = parse_context(@utf8.decode(bytes[:size]))
  for (name, value) in pairs {
    @env.set_env_var(name, value)
  }
}

///|
fn parse_context(text : String) -> Array[(String, String)] raise {
  let result = []
  let seen : Map[String, Bool] = Map([])
  for line in text.split("\n") {
    if line.is_empty() {
      continue
    }
    guard line.split_once("=") is Some((name, value)) &&
      value.length() <= 256 &&
      !value.contains_any(chars="\r\u0000") else {
      fail("invalid maintenance context")
    }
    let name = name.to_owned()
    guard !seen.contains(name) &&
      name
      is ("OPENLEPUS_ROLE"
      | "OPENLEPUS_SERVICES"
      | "OPENLEPUS_LAN"
      | "OPENLEPUS_WAN"
      | "OPENLEPUS_BOOT_SESSION") else {
      fail("invalid maintenance context key")
    }
    seen[name] = true
    result.push((name, value.to_owned()))
  }
  result
}
