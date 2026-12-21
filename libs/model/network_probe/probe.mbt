///|
pub const PATH : String = "/api/v1/diagnostics/probe"

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum Request {
  Echo(String)
  Resolve(name~ : String, resolver~ : String?, ipv6~ : Bool)
}

///|
fn numeric_target(value : String) -> Bool {
  value.length() <= 15 && @model.ipv4_bytes(value) is Some(_)
}

///|
pub fn Request::valid(self : Request) -> Bool {
  match self {
    Echo(target) => numeric_target(target)
    Resolve(name~, resolver~, ipv6~) =>
      name.length() <= 254 &&
      @dns.Lookup::new(name, 0, ipv6~) is Some(_) &&
      (match resolver {
        None => true
        Some(value) =>
          numeric_target(value) &&
          @model.ipv4_bytes(value) is Some(bytes) &&
          bytes[0] < 224 &&
          value != "0.0.0.0"
      })
  }
}

///|
pub fn Request::encode(self : Request) -> String raise {
  guard self.valid() else { fail("invalid diagnostic request") }
  @json.to_json(self).stringify()
}

///|
pub fn Request::decode(body : String) -> Request raise {
  guard @utf8.encode(body).length() <= 512 else {
    fail("diagnostic request too large")
  }
  let request : Request = @json.from_json(
    @json.parse(body, reject_duplicate_keys=true),
  )
  guard request.valid() else { fail("invalid diagnostic request") }
  request
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum RecordKind {
  A
  AAAA
  Cname
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct Record {
  owner : String
  kind : RecordKind
  value : String
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum Outcome {
  EchoReply(Int64)
  EchoNoReply
  DnsAnswer(resolver~ : String, rcode~ : Int32, records~ : Array[Record])
  DnsTimeout(String)
  Unavailable
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct Response {
  request : Request
  outcome : Outcome
}

///|
fn printable(value : String) -> Bool {
  value.length() <= 255 && value.iter().all(c => c >= ' ' && c <= '~')
}

///|
fn Response::valid(self : Response) -> Bool {
  self.request.valid() &&
  (match (self.request, self.outcome) {
    (_, Unavailable) => true
    (Echo(_), EchoReply(ms)) => ms >= 0L
    (Echo(_), EchoNoReply) => true
    (Resolve(..), DnsTimeout(resolver)) => numeric_target(resolver)
    (Resolve(..), DnsAnswer(resolver~, rcode~, records~)) =>
      numeric_target(resolver) &&
      rcode is (0..<=15) &&
      records.length() <= 128 &&
      records.iter().all(r => printable(r.owner) && printable(r.value))
    _ => false
  })
}

///|
pub fn Response::encode(self : Response) -> String raise {
  guard self.valid() else { fail("invalid diagnostic response") }
  let body = @json.to_json(self).stringify()
  guard @utf8.encode(body).length() <= 131072 else {
    fail("diagnostic response too large")
  }
  body
}

///|
pub fn Response::decode(body : String) -> Response raise {
  guard @utf8.encode(body).length() <= 131072 else {
    fail("diagnostic response too large")
  }
  let result : Response = @json.from_json(
    @json.parse(body, reject_duplicate_keys=true),
  )
  guard result.valid() else { fail("invalid diagnostic response") }
  result
}
