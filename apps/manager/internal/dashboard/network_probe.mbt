///|
/// Names in a decoded DNS answer remain data, including on a terminal.
fn probe_name(wire : Bytes) -> String {
  let parts : Array[String] = []
  let mut index = 0
  while index < wire.length() && wire[index] != 0 {
    let size = wire[index].to_int()
    index += 1
    guard size <= 63 && index + size <= wire.length() else { return "?" }
    parts.push(
      String::from_iter(
        wire[index:index + size]
        .iter()
        .map(b => {
          if b >= 33 && b <= 126 && b != 46 && b != 92 {
            b.to_int().to_char().unwrap()
          } else {
            '?'
          }
        }),
      ),
    )
    index += size
  }
  if parts.is_empty() {
    "."
  } else {
    parts.join(".")
  }
}

///|
fn probe_record(record : @dns.LookupRecord) -> @probe.Record {
  let (kind, value) : (@probe.RecordKind, String) = match record.value {
    Address4(bytes) =>
      (A, bytes.iter().map(b => b.to_int().to_string()).to_array().join("."))
    Address6(bytes) => (AAAA, @socket.IpAddr::v6(bytes).to_string())
    Alias(bytes) => (Cname, probe_name(bytes))
  }
  { owner: probe_name(record.owner), kind, value, }
}

///|
async fn execute_probe(request : @probe.Request) -> @probe.Outcome {
  match request {
    Echo(target) =>
      match @icmp.probe(target) {
        Reply(ms) => EchoReply(ms)
        NoReply => EchoNoReply
      }
    Resolve(name~, resolver~, ipv6~) => {
      let resolver = match resolver {
        Some(value) => value
        None => {
          guard @router.snapshot() is Some(reading) &&
            reading.state.controller == Some(Current) else {
            return Unavailable
          }
          reading.state.settings.lan
        }
      }
      match @dnslookup.lookup(resolver + ":53", name, ipv6~) {
        Timeout => DnsTimeout(resolver)
        Answer(rcode~, records~) => {
          guard records.length() <= 128 else { return Unavailable }
          DnsAnswer(resolver~, rcode~, records=records.map(probe_record))
        }
      }
    }
  }
}

///|
/// Owner-authenticated explicit POST, never replayed by subscriptions. One
/// diagnostic runs at a time. Socket deadlines belong to the shared adapters;
/// the outer deadline also bounds a missing local-controller observation.
async fn network_probe(
  call : @protocol.Call,
  lang : @ui.Locale,
  reader : &@io.BinaryReader,
  busy : Ref[Bool],
  execute~ : async (@probe.Request) -> @probe.Outcome = execute_probe,
) -> ResultBody {
  guard call.origin == "https://" + call.host && call.mime == "application/json" else {
    return message(lang, 403, LocalOnly)
  }
  guard read_body(reader, limit=512) is Some(body) else {
    return message(lang, 413, SettingsLarge)
  }
  let request = @probe.Request::decode(@utf8.decode(body)) catch {
    _ => return message(lang, 400, SettingsFormat)
  }
  guard !busy.val else { return message(lang, 503, Unavailable) }
  busy.val = true
  defer {
    busy.val = false
  }
  let outcome = @async.with_timeout_opt(4000, () => execute(request)).unwrap_or(
    @probe.Outcome::Unavailable,
  ) catch {
    err if @async.is_being_cancelled() => raise err
    _ => @probe.Outcome::Unavailable
  }
  let response : @probe.Response = { request, outcome, }
  let body = response.encode() catch {
    _ => return message(lang, 503, Unavailable)
  }
  asset("application/json", @utf8.encode(body))
}
