///|
pub fn request(
  http_method : String,
  path : String,
  body : String,
  timeout : Int32,
  limit : Int32,
  done : (Int32, String, String, String) -> Unit,
) -> @browser.Resource {
  let req = @browser.request(http_method, path)
  req.header("Accept", "application/json")
  req.header("Accept-Language", @browser.language())
  req.header("Content-Type", "application/json")
  req.send(body, timeout, limit, (res, text, ok) => {
    if ok {
      done(
        res.status(),
        text,
        res.header("X-OpenLepus-Code"),
        res.header("X-OpenLepus-Operation"),
      )
    } else {
      done(0, "", "", "")
    }
  })
}

///|
pub fn upload(
  file : @browser.File,
  path : String,
  confirmation : String,
  timeout : Int32,
  sent : (Double, Double, Bool) -> Unit,
  received : (Int32, String, String, String, Bool) -> Unit,
) -> @browser.Resource {
  let req = @browser.request("POST", path)
  req.header("Content-Type", "application/octet-stream")
  req.header("Accept-Language", @browser.language())
  if confirmation != "" {
    req.header("X-OpenLepus-Confirm", confirmation)
  }
  req.upload(file, timeout, (n, total) => sent(n, total, total > 0), (
    res,
    text,
    complete,
  ) => {
    received(
      res.status(),
      text,
      res.header("X-OpenLepus-Code"),
      res.header("X-OpenLepus-Operation"),
      complete,
    )
  })
}

///|
pub fn availability(callback : (Bool) -> Unit) -> @browser.Resource {
  @browser.subscribe("openlepus-transfer", v => callback(v == "true"))
}

///|
pub fn set_availability(enabled : Bool) -> Unit {
  @browser.publish("openlepus-transfer", enabled.to_string())
}

///|
pub fn load_recovery(
  timeout : Int32,
  done : (Bool) -> Unit,
) -> @browser.Resource {
  @browser.load("recovery", timeout, done)
}
