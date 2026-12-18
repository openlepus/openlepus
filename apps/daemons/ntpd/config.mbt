///|
/// The controller supplies the active LAN address. The service profile does
/// not gate the clock owner: it may run on every wired image, but the LAN
/// listener is only opened when the controller passes "lan".
priv struct Config {
  pidfile : String
  listen : @socket.Addr
  serve : Bool
}

///|
fn endpoint(value : String) -> @socket.Addr raise {
  @runtime.endpoint(value[:], 123)
}

///|
fn config(args : Array[String], lan : String?, wan : String?) -> Config raise {
  guard args is [_, "--pid-file=/run/ntp.pid", address, serve] &&
    lan is Some(dev) &&
    @ports.accepts_lan(dev[:], wan) &&
    serve is ("lan" | "-") else {
    fail("invalid NTP worker")
  }
  { pidfile: "/run/ntp.pid", listen: endpoint(address), serve: serve == "lan", }
}

///|
const SOURCES = "/run/wan.ntp"

///|
/// Canonical dotted decimal only. A numeric endpoint must not resolve a
/// name, and the clock owner never queries DNS to find its own sources.
fn ipv4(text : StringView) -> UInt32? {
  guard text.length() <= 15 else { return None }
  let parts = text.split(".").to_array()
  guard parts.length() == 4 else { return None }
  let mut value = 0U
  for part in parts {
    let number = @string.parse_uint(part, radix=10) catch { _ => return None }
    guard number <= 255U && number.to_string() == part.to_owned() else {
      return None
    }
    value = (value << 8) | number
  }
  Some(value)
}

///|
/// Parse the controller's atomic upstream snapshot. Each line is one IPv4
/// address followed by "@wan". An empty file revokes every source. Reject a
/// partial or duplicated set instead of trusting the first usable prefix.
fn parse_sources(text : String) -> Array[String] {
  let sources : Array[String] = []
  for line in text.split("\n") {
    if line.is_empty() {
      continue
    }
    let address = match line.split_once("@") {
      Some((ip, "wan")) => ip
      _ => return []
    }
    guard ipv4(address) is Some(value) &&
      value != 0U &&
      (value >> 24) is (1..<=223) &&
      value >> 24 != 127U &&
      !sources.contains(address.to_owned()) &&
      sources.length() < 4 else {
      return []
    }
    sources.push(address.to_owned())
  }
  sources
}

///|
#derive(Eq)
priv struct Sources {
  revision : String
  addresses : Array[String]
}

///|
fn sources(text : String) -> Sources {
  match text.split_once("\n") {
    Some((header, body)) if header.has_prefix("revision=") &&
      header.length() > 9 =>
      {
        revision: header.to_owned(),
        addresses: parse_sources(body.to_owned()),
      }
    _ => { revision: "", addresses: [], }
  }
}

///|
async fn read_sources() -> Sources {
  let text = @fs.read_text(SOURCES) catch {
    err if @async.is_being_cancelled() => raise err
    _ => return sources("")
  }
  sources(text)
}

///|
test "the source file accepts at most four canonical addresses" {
  assert_eq(parse_sources(""), [])
  assert_eq(parse_sources("192.0.2.1@wan\n"), ["192.0.2.1"])
  assert_eq(parse_sources("192.0.2.1@wan\n192.0.2.2@wan\n"), [
    "192.0.2.1", "192.0.2.2",
  ])
  assert_eq(parse_sources("192.0.2.1@wan\n192.0.2.1@wan\n"), [])
  assert_eq(parse_sources("192.0.2.1@eth0\n"), [])
  assert_eq(parse_sources("192.0.2.1\n"), [])
  assert_eq(parse_sources("127.0.0.1@wan\n"), [])
  assert_eq(parse_sources("0.0.0.0@wan\n"), [])
}
