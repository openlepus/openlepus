///|
#external
pub type Resource

///|
pub fn Resource::release(self : Resource) -> Unit = "host" "release"

///|
/// Own host callbacks until completion, replacement or page suspension.
#external
pub type Scope

///|
pub fn Scope::new() -> Scope = "host" "scope"

///|
pub fn Scope::keep(self : Scope, resource : Resource) -> Unit = "host" "keep"

///|
pub fn Scope::clear(self : Scope) -> Unit = "host" "clear"

///|
pub fn on(
  id : String,
  event : String,
  prevent : Bool,
  callback : () -> Unit,
) -> Resource = "host" "on"

///|
pub fn on_form(id : String, callback : () -> Unit) -> Resource = "host" "onForm"

///|
pub fn page(hide : (Bool) -> Unit, restore : () -> Unit) -> Resource = "host" "page"

///|
pub fn timer(ms : Int32, callback : () -> Unit) -> Resource = "host" "timer"

///|
pub fn monotonic() -> Double = "host" "monotonic"

///|
pub fn copy(id : String, done : (Bool) -> Unit) -> Resource = "host" "copy"

///|
pub fn request(
  http_method : String,
  path : String,
  body : String,
  timeout : Int32,
  limit : Int32,
  done : (Int32, String, String, String) -> Unit,
) -> Resource = "host" "request"

///|
pub fn has(id : String) -> Bool = "host" "has"

///|
pub fn value(id : String) -> String = "host" "value"

///|
pub fn checked(id : String) -> Bool = "host" "checked"

///|
pub fn set_checked(id : String, value : Bool) -> Unit = "host" "setChecked"

///|
pub fn disabled(id : String, value : Bool) -> Unit = "host" "disabled"

///|
pub fn is_disabled(id : String) -> Bool = "host" "isDisabled"

///|
pub fn valid(id : String) -> Bool = "host" "valid"

///|
pub fn action(id : String) -> String = "host" "action"

///|
#external
pub type File

///|
#external
pub type Buffer

///|
pub fn file(id : String) -> File = "host" "file"

///|
pub fn File::name(self : File) -> String = "host" "fileName"

///|
pub fn File::size(self : File) -> Int32 = "host" "fileSize"

///|
pub fn File::read(
  self : File,
  start : Int32,
  end : Int32,
  done : (Buffer) -> Unit,
) -> Resource = "host" "read"

///|
pub fn Buffer::byte(self : Buffer, i : Int32) -> Int32 = "host" "byte"

///|
pub fn Buffer::size(self : Buffer) -> Int32 = "host" "bufferSize"

///|
pub fn upload(
  file : File,
  path : String,
  confirmation : String,
  timeout : Int32,
  sent : (Double, Double, Bool) -> Unit,
  received : (Int32, String, String, String, Bool) -> Unit,
) -> Resource = "host" "upload"

///|
pub fn events(
  path : String,
  receive : (String) -> Unit,
  failed : () -> Unit,
) -> Resource = "host" "events"

///|
pub fn availability(callback : (Bool) -> Unit) -> Resource = "host" "availability"

///|
pub fn set_availability(enabled : Bool) -> Unit = "host" "setAvailability"

///|
pub fn load_recovery(timeout : Int32, done : (Bool) -> Unit) -> Resource = "host" "loadRecovery"
