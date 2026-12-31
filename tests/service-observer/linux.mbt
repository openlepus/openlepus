///|
extern "C" fn terminal() -> Int32 = "mc_terminal"

///|
#borrow(buf)
extern "C" fn read(fd : Int32, buf : FixedArray[Byte], size : UInt64) -> Int64 = "read"

///|
extern "C" fn last_errno() -> Int32 = "moonbit_rt_get_errno"

///|
fn read_command(buf : FixedArray[Byte]) -> Int32 {
  for ;; {
    let n = read(0, buf, buf.length().to_uint64())
    if n >= 0L || last_errno() != 4 { // retry only EINTR
      return n.to_int()
    }
  }
}

///|
#borrow(path)
extern "C" fn check_access(path : Bytes, mode : Int32) -> Int32 = "access"

///|
fn access(path : Bytes, mode : Int32) -> Int32 {
  if check_access(path, mode) == 0 {
    0
  } else {
    last_errno()
  }
}

///|
#borrow(name, out)
extern "C" fn ipv4_snapshot(
  name : Bytes,
  out : FixedArray[UInt32],
  cap : Int32,
) -> Int32 = "mc_wan_addresses"

///|
fn wan_addresses() -> Int32 {
  for cap = 16; ; cap = cap * 2 {
    let out = FixedArray::make(cap, 0U)
    let n = ipv4_snapshot(b"eth1\x00", out, cap)
    if n == -2 && cap < 65536 {
      continue
    }
    guard n >= 0 else { return -1 }
    for i = 0; i < n; i = i + 2 {
      let a = out[i]
      println(
        "owner: wan inet \{a >> 24}.\{(a >> 16) & 255U}.\{(a >> 8) & 255U}.\{a & 255U}/\{out[i+1].popcnt()}",
      )
    }
    return 0
  }
}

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
extern "C" fn action(line : Bytes, size : Int32) -> Int32 = "mc_action"

///|
extern "C" fn disable_forwarding() -> Int32 = "mc_disable_forwarding"
