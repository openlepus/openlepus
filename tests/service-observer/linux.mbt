///|
extern "C" fn terminal() -> Int32 = "mc_terminal"

///|
#borrow(buf)
extern "C" fn read_command(buf : FixedArray[Byte], size : Int32) -> Int32 = "mc_read"

///|
#borrow(path)
extern "C" fn access(path : Bytes, mode : Int32) -> Int32 = "mc_access"

///|
extern "C" fn wan_addresses() -> Int32 = "mc_wan_addresses"

///|
extern "C" fn pidfd(pid : Int32) -> Int32 = "mc_pidfd"

///|
extern "C" fn send_signal(fd : Int32, sig : Int32) -> Int32 = "mc_signal"

///|
extern "C" fn close(fd : Int32) -> Int32 = "close"

///|
extern "C" fn signal(pid : Int32, sig : Int32) -> Int32 = "kill"

///|
#borrow(path)
extern "C" fn duplicate_owner(path : Bytes) -> Int32 = "mc_duplicate_owner"

///|
#borrow(line)
extern "C" fn action(line : Bytes) -> Int32 = "mc_action"
