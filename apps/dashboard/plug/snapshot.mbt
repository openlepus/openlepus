///|
/// Keep byte counters as doubles so differences do not wrap at 32 bits.
priv struct Snapshot {
  fields : Map[String, Json]
}

///|
fn Snapshot::number(self : Snapshot, key : String) -> Double {
  if self.fields.get(key) is Some(Number(n, ..)) {
    n
  } else {
    0.0
  }
}

///|
fn Snapshot::label(self : Snapshot, key : String) -> String {
  if self.fields.get(key) is Some(String(s)) {
    s
  } else {
    ""
  }
}

///|
fn Snapshot::counter(self : Snapshot, key : String, link : Int32) -> Double {
  if self.fields.get(key) is Some(Array(items)) &&
    items.get(link) is Some(Number(n, ..)) {
    n
  } else {
    0.0
  }
}

///|
fn Snapshot::guest(self : Snapshot) -> Bool {
  self.fields.get("guest") is Some(True)
}

///|
fn get_json(path : String, timeout : Int32, done : (Json) -> Unit) -> Unit {
  @browser.request("GET", path).send("", timeout, 8192, (r, body, ok) => {
    if ok && r.status() == 200 {
      done(decode_response(body))
    } else {
      done(@json.null)
    }
  })
  |> ignore
}

///|
fn integer(n : Double) -> Bool {
  n.abs() <= 9007199254740991.0 && n.trunc() == n
}

///|
fn valid_pool(pool : Json) -> Bool {
  guard pool
    is {
      "first": String(_),
      "last": String(_),
      "mask": String(_),
      "gateway": String(_),
      "dns": String(_),
      "lease_s": Number(seconds, ..),
      "rows": Array(rows),
      ..
    } else {
    return false
  }
  integer(seconds) &&
  rows.length() <= 4 &&
  rows.all(row => {
    row
    is {
      "ip": String(_),
      "mac": String(_),
      "name_hex": String(_),
      "left_s": Number(left, ..),
      ..
    } &&
    integer(left) &&
    left > 0.0
  })
}

///|
fn receive_metrics(data : Json, pool : Json?) -> Unit {
  guard data is Object(fields) &&
    data is { "ms": Number(ms, ..), "rx": Array(_), "tx": Array(_), .. } &&
    integer(ms) else {
    return lost_metrics()
  }
  if pool is Some(value) {
    fields["pool"] = if valid_pool(value) { value } else { @json.null }
  }
  show_metrics({ fields, })
}

///|
/// Release the browser's
/// automatic retry before scheduling our bounded backoff, including HTTP 503.
fn bind_feed() -> Unit {
  let stream = @browser.Scope::new()
  let deadline = @browser.Scope::new()
  let mut delay = 1000
  fn close() {
    deadline.clear()
    stream.clear()
    observe_relay(-1, false)
  }
  letrec connect = () => {
    close()
    fn lost() {
      close()
      lost_metrics()
      stream.keep(@browser.timer(delay, connect))
      delay = (delay * 2).min(15000)
    }
    fn arm() {
      deadline.clear()
      deadline.keep(@browser.timer(5000, lost))
    }
    arm()
    stream.keep(
      @browser.events(
        "/events?dashboard",
        body => {
          let data = decode_response(body)
          match data {
            { "hardware": hardware, .. } => {
              arm()
              delay = 1000
              let pool = match data {
                { "pool": value, .. } if hardware
                  is { "profile": Number(n, ..), .. } &&
                  n != 0.0 => Some(value)
                _ => None
              }
              receive_metrics(hardware, pool)
            }
            _ => observe_relay(relay_state(data), false)
          }
        },
        lost,
      ),
    )
  }
  @browser.page(_ => close(), connect) |> ignore
  connect()
}

///|
/// Use the browser JSON parser to keep the firmware bundle small.
fn decode_response(body : String) -> Json {
  let result = @js.try_sync(() => {
    @js.any(@js_convert.to_json(@js.json_parse(body)))
  }) catch {
    _ => return @json.null
  }
  result.cast()
}
