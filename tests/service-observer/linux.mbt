///|
#borrow(buf)
extern "C" fn start(buf : FixedArray[Byte], size : Int32) -> Int32 = "mc_start"

///|
extern "C" fn setup(direct : Bool, external : Int32) -> Int32 = "mc_setup"

///|
#borrow(buf)
extern "C" fn read_command(buf : FixedArray[Byte], size : Int32) -> Int32 = "mc_read"

///|
extern "C" fn boot_us() -> Int64 = "boot_us"

///|
extern "C" fn usleep(microseconds : UInt32) -> Int32 = "usleep"

///|
extern "C" fn signal(pid : Int32, sig : Int32) -> Int32 = "kill"

///|
extern "C" fn census(disabled : Bool) -> Int32 = "mc_census"

///|
extern "C" fn snapshot() -> Unit = "mc_snapshot"

///|
extern "C" fn wan_status() -> Int32 = "mc_wan_status"

///|
extern "C" fn dns_status() -> Unit = "mc_dns_status"

///|
extern "C" fn duplicate_owner() -> Int32 = "mc_duplicate_owner"

///|
#borrow(line)
extern "C" fn interrupt(role : Int32, line : Bytes) -> Int32 = "mc_interrupt"

///|
#borrow(line)
extern "C" fn action(line : Bytes) -> Int32 = "mc_action"
