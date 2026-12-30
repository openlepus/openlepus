///|
extern "C" fn guarded_power() -> Int32 = "guarded_power"

///|
#borrow(value)
extern "C" fn check_power(op : Int32, value : Bytes) -> Int32 = "check_power"

///|
extern "C" fn snapshot_hardware(
  leases : Int32,
  answers : Int32,
  wan : Int32,
) -> Unit = "snapshot_hardware"

///|
fn decode(bytes : BytesView, trial : Int32) -> Int32 {
  let (r, n) = @http1.request(bytes, limits={ head: 1536, fields: 32, }) catch {
    Partial => return -1
    _ => return 400
  }
  if n != bytes.length() || r.expects || r.version != "HTTP/1.1" {
    return 400
  }
  match r.body {
    Empty | Sized(0) => ()
    _ => return 400
  }
  let op = match (r.verb, r.target) {
    ("GET", "/") => 1
    ("GET", "/app.js") => 9
    ("GET", "/style.css") => 10
    ("GET", "/icons.svg") => 11
    ("GET", "/mark.webp") => 12
    ("GET", "/state") => 3
    ("GET", "/events") => 4
    ("GET", "/events?dashboard") => 17
    ("GET", "/hardware") => 8
    ("GET", "/leases") => 16
    ("POST", "/power/confirm") => if guarded_power() == 1 { 15 } else { 404 }
    ("POST", "/off") => 5
    ("POST", "/on") => 6
    ("POST", "/cycle") => 7
    ("GET", "/trial") if !MANUAL_RECOVERY => trial_page()
    ("GET", "/recovery") if MANUAL_RECOVERY => trial_page()
    ("POST", "/trial/confirm" | "/recovery") => {
      let manual = MANUAL_RECOVERY
      if manual != (r.target == "/recovery") {
        return 404
      }
      let header = if manual {
        "x-openlepus-recovery"
      } else {
        "x-openlepus-trial"
      }
      let mut token = None
      for field in r.fields {
        let (name, value) = field.ascii()
        if name == header {
          if token is Some(_) {
            return 403
          }
          token = Some(value)
        }
      }
      guard token is Some(value) else { return 403 }
      confirm_trial(trial, value)
    }
    _ => 404
  }
  if op == 15 || (op >= 5 && op <= 7 && guarded_power() == 1) {
    let mut value = b""
    let size = if op == 15 { 7 } else { 32 }
    for field in r.fields {
      if field.name == b"x-openlepus-power" {
        if value.length() != 0 || field.value.length() != size {
          return 403
        }
        value = field.value
      }
    }
    if value.length() != size || trial != (if MANUAL_RECOVERY { 4 } else { 2 }) {
      return 403
    }
    if op == 15 {
      return if value == b"confirm" && check_power(op, value) == 1 {
        15
      } else {
        403
      }
    }
    let valid = check_power(op, value) == 1
    if !@plug.power_allowed(trial, op, valid) {
      return 403
    }
  }
  if compressed(op) {
    for field in r.fields {
      let (name, value) = field.ascii()
      if name == "accept-encoding" && !@encoding.accepts_gzip(value) {
        return 406
      }
    }
  }
  op
}

///|
fn compressed(op : Int32) -> Bool {
  op == 1 || (op >= 9 && op <= 12)
}

///|
fn response_head(op : Int32, size : Int32) -> Bytes {
  let mime = match op {
    1 => "text/html; charset=utf-8"
    9 => "text/javascript; charset=utf-8"
    10 => "text/css; charset=utf-8"
    11 => "image/svg+xml"
    12 => "image/webp"
    4 | 17 => "text/event-stream"
    15 => "text/plain"
    13 => "text/html; charset=utf-8"
    _ => "application/json"
  }
  let code = if op >= 400 { op } else { 200 }
  @http1.Response::of(
    code,
    fields=[
      @header.Header::of("content-type", mime),
      @header.Header::of("cache-control", "no-store"),
      @header.Header::of("x-frame-options", "DENY"),
      ..if compressed(op) {
        [@header.Header::of("content-encoding", "gzip")]
      } else {
        []
      },
      ..if compressed(op) || op == 406 {
        [@header.Header::of("vary", "Accept-Encoding")]
      } else {
        []
      },
    ],
    reason=@http1.phrase(code),
    body=if op == 4 || op == 17 { Closed } else { Sized(size) },
    keep_alive=false,
  ).encode()
}
