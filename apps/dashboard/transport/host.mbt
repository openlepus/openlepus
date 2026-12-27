///|
pub fn request(
  http_method : String,
  path : String,
  body : String,
  timeout : Int32,
  limit : Int32,
  done : (Int32, String, String, String) -> Unit,
) -> @browser.Resource = "host" "request"

///|
pub fn upload(
  file : @browser.File,
  path : String,
  confirmation : String,
  timeout : Int32,
  sent : (Double, Double, Bool) -> Unit,
  received : (Int32, String, String, String, Bool) -> Unit,
) -> @browser.Resource = "host" "upload"

///|
pub fn availability(callback : (Bool) -> Unit) -> @browser.Resource = "host" "availability"

///|
pub fn set_availability(enabled : Bool) -> Unit = "host" "setAvailability"

///|
pub fn load_recovery(
  timeout : Int32,
  done : (Bool) -> Unit,
) -> @browser.Resource = "host" "loadRecovery"
