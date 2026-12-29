///|
#borrow(buf)
extern "C" fn copy_request(buf : Bytes) -> Unit = "copy_request"

///|
#borrow(buf)
extern "C" fn store_header(buf : Bytes, size : Int32) -> Unit = "store_header"

///|
extern "C" fn payload_size(op : Int32) -> Int32 = "payload_size"

///|
extern "C" fn snapshot_hardware() -> Unit = "snapshot_hardware"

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
  match (r.verb, r.target) {
    ("GET", "/") => 1
    ("GET", "/ui.wasm") => 2
    ("GET", "/state") => 3
    ("GET", "/events") => 4
    ("GET", "/hardware") => 8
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
}

///|
fn respond(op : Int32, _relay : Int32) -> Unit {
  if op == -1 {
    return
  }
  if op == 8 {
    snapshot_hardware()
  }
  let mime = match op {
    1 => "text/html"
    2 => "application/wasm"
    4 => "text/event-stream"
    13 => "text/html; charset=utf-8"
    _ => "application/json"
  }
  let code = if op >= 400 { op } else { 200 }
  let data = @http1.Response::of(
    code,
    fields=[
      @header.Header::of("content-type", mime),
      @header.Header::of("cache-control", "no-store"),
    ],
    reason=@http1.phrase(code),
    body=if op == 4 { Closed } else { Sized(payload_size(op)) },
    keep_alive=false,
  ).encode()
  store_header(data, data.length())
}
