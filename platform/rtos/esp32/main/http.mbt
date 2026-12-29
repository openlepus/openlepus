///|
extern "C" fn guarded_power() -> Int32 = "guarded_power"

///|
#borrow(value)
extern "C" fn check_power(op : Int32, value : Bytes) -> Int32 = "check_power"

///|
let failures : Ref[Int32] = Ref(0)

///|
let blocked_until : Ref[Int64] = Ref(0L)

///|
#borrow(buf)
extern "C" fn copy_request(buf : Bytes) -> Unit = "copy_request"

///|
#borrow(buf)
extern "C" fn store_header(buf : Bytes, size : Int32) -> Unit = "store_header"

///|
extern "C" fn payload_size(op : Int32) -> Int32 = "payload_size"

///|
extern "C" fn snapshot_hardware(
  leases : Int32,
  answers : Int32,
  wan : Int32,
) -> Unit = "snapshot_hardware"

///|
extern "C" fn select_stream(mode : Int32) -> Unit = "select_stream"

///|
fn decode(event : Int32, trial : Int32) -> Int32 {
  let bytes = Bytes::make(event, 0)
  copy_request(bytes)
  let (r, n) = @http1.request(bytes[:], limits={ head: 1536, fields: 32, }) catch {
    Partial => return -1
    _ => return 400
  }
  if n != event || r.expects || r.version != "HTTP/1.1" {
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
    ("GET", "/events" | "/events?dashboard") => {
      select_stream(if r.target == "/events" { 0 } else { 1 })
      4
    }
    ("GET", "/hardware") => 8
    ("GET", "/leases") => lease_page()
    ("POST", "/unlock") => if guarded_power() == 1 { 15 } else { 404 }
    ("POST", "/off") => 5
    ("POST", "/on") => 6
    ("POST", "/cycle") => 7
    ("GET", "/trial") => trial_page()
    ("POST", "/trial/confirm") => {
      for field in r.fields {
        let (name, value) = field.ascii()
        if name == "x-openlepus-trial" {
          return confirm_trial(trial, value)
        }
      }
      403
    }
    _ => 404
  }
  if op == 15 || (op >= 5 && op <= 7 && guarded_power() == 1) {
    let mut value = b""
    let size = if op == 15 { 6 } else { 32 }
    for field in r.fields {
      if field.name == b"x-openlepus-power" {
        if value.length() != 0 || field.value.length() != size {
          return 403
        }
        value = field.value
      }
    }
    if value.length() != size || trial != 2 {
      return 403
    }
    if op == 15 {
      let t = now()
      if t < blocked_until.val {
        return 429
      }
      let count = @plug.pin_failures(failures.val, check_power(op, value) == 1)
      failures.val = count
      if count == 5 {
        blocked_until.val = t + 60000L
        failures.val = 0
        return 429
      }
      return if count == 0 { 15 } else { 403 }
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
fn respond(op : Int32, _relay : Int32) -> Unit {
  if op == -1 {
    return
  }
  if op == 8 {
    let (leases, answers, wan) = service_stats()
    snapshot_hardware(leases, answers, wan)
  }
  let mime = match op {
    1 => "text/html; charset=utf-8"
    9 => "text/javascript; charset=utf-8"
    10 => "text/css; charset=utf-8"
    11 => "image/svg+xml"
    12 => "image/webp"
    4 => "text/event-stream"
    15 => "text/plain"
    13 => "text/html; charset=utf-8"
    _ => "application/json"
  }
  let code = if op >= 400 { op } else { 200 }
  let data = @http1.Response::of(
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
    body=if op == 4 { Closed } else { Sized(payload_size(op)) },
    keep_alive=false,
  ).encode()
  store_header(data, data.length())
}
