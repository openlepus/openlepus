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
fn read_snapshot(
  initial : Bool,
  ok : (Snapshot) -> Unit,
  failed : () -> Unit,
) -> Unit {
  get_json("/hardware", 4000, data => {
    guard data is Object(fields) &&
      data is { "ms": Number(ms, ..), "rx": Array(_), "tx": Array(_), .. } &&
      integer(ms) else {
      return failed()
    }
    let details = @browser.by_id("lease-details")
    if details.exists() && (initial || details.has_attr("open")) {
      get_json("/leases", 2000, pool => {
        fields["pool"] = if valid_pool(pool) { pool } else { @json.null }
        ok({ fields, })
      })
    } else {
      ok({ fields, })
    }
  })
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
