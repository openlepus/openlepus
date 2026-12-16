///|
fn c_string(value : String) -> Bytes {
  @utf8.encode(value + "\u0000")
}

///|
extern "C" fn parent_pid() -> Int32 = "getppid"

///|
extern "C" fn process_id() -> Int32 = "getpid"

///|
#borrow(buf)
extern "C" fn read_layout(buf : FixedArray[Byte], size : Int32) -> Int32 = "lepus_role_layout"

///|
#borrow(buf)
extern "C" fn read_command(
  pid : Int32,
  buf : FixedArray[Byte],
  size : Int32,
) -> Int32 = "lepus_role_command"

///|
#borrow(expected)
extern "C" fn matches_image(pid : Int32, expected : Bytes) -> Bool = "lepus_role_image"

///|
#borrow(path)
extern "C" fn acquire(path : Bytes) -> Int32 = "lepus_role_lock"

///|
extern "C" fn restricted_root() -> Bool = "lepus_restricted_root"

///|
extern "C" fn follow_controller(parent : Int32) -> Bool = "lepus_follow_controller"

///|
extern "C" fn restrict_fixture(
  uid : Int32,
  gid : Int32,
  parent : Int32,
) -> Bool = "lepus_restrict_fixture"
