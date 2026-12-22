///|
/// moonhttp validates pseudo-fields, framing and connection-specific fields.
/// Normalize only the HTTP/2 differences before applying the same policy.
pub fn admit_http2(
  fields : Array[@header.Header],
  address : String,
  verify : (String) -> Bool,
) -> Result[(Call, Bool, String), Int32] {
  let mut authority = None
  let mut host = None
  let mut target = ""
  let mut verb = ""
  let mut scheme = ""
  let mut length = 0
  let mut expects = false
  let cookies = []
  let regular = []
  for h in fields {
    let (k, v) = h.ascii()
    match k {
      ":authority" => authority = Some(v)
      ":method" => verb = v
      ":path" => target = v
      ":scheme" => scheme = v
      "host" => {
        guard host is None else { return Err(400) }
        host = Some(v)
      }
      "cookie" => cookies.push(v)
      "content-length" => {
        length = @string.parse_int(v) catch { _ => return Err(400) }
        guard length >= 0 else { return Err(400) }
        regular.push(h)
      }
      "expect" => {
        expects = true
        regular.push(h)
      }
      _ => regular.push(h)
    }
  }
  guard scheme == "https" &&
    (host is None || authority is None || authority == host) else {
    return Err(400)
  }
  regular.push(
    @header.Header::of("host", authority.unwrap_or(host.unwrap_or(""))),
  )
  if !cookies.is_empty() {
    regular.push(@header.Header::of("cookie", cookies.join("; ")))
  }
  let request : @http1.Request = {
    verb,
    target,
    version: "HTTP/1.1",
    fields: regular,
    body: if length == 0 {
      Empty
    } else {
      Sized(length)
    },
    expects,
    keep_alive: true,
  }
  match admit(request, address, verify) {
    Ok((call, cookie)) if call.encode().length() <= PREFIX + MAX_METADATA =>
      Ok(
        (
          if call.kind is Poll {
            { ..call, kind: Observe, }
          } else {
            call
          },
          expects,
          cookie,
        ),
      )
    Ok(_) => Err(400)
    Err(code) => Err(code)
  }
}

///|
pub fn http2_rejection(
  status : Int32,
  fields : Array[@header.Header],
) -> Array[@header.Header] {
  let mut target = ""
  for h in fields {
    if h.name == b":path" {
      target = h.ascii().1
    }
  }
  [
    @header.Header::of(":status", status.to_string()),
    ..refusal_fields(status, target),
  ]
}

///|
pub fn Answer::http2_headers(self : Answer) -> Array[@header.Header] raise {
  let fields = [@header.Header::of(":status", self.status.to_string())]
  for h in external(self).fields {
    if h.name != b"connection" && h.name != b"transfer-encoding" {
      fields.push(h)
    }
  }
  fields
}
