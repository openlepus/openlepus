///|
// pthread_t is one native word on the Linux host and ARM64 musl guest.
// Only pass it back to libc on this thread before the next suspension.
#external
priv type Thread

///|
extern "C" fn current_thread() -> Thread = "pthread_self"

///|
#borrow(name)
extern "C" fn name_thread(thread : Thread, name : Bytes) -> Int32 = "pthread_setname_np"

///|
fn set_name(name : Bytes) -> Int32 {
  name_thread(current_thread(), name)
}

///|
/// A decimal UInt32 fits in Linux's 15-byte task name, even after "dhcp-".
fn progress(role : @roles.Role, tick : UInt32) -> String raise {
  guard role is (Dhcp | Dns) else { fail("fixture required") }
  (if role == Dhcp { "dhcp-" } else { "dns-" }) + tick.to_string()
}

///|
/// Keep observation private to this process. The real LAN services remain
/// with dnsmasq in both layouts. No listener, lease file or controller event.
pub async fn run(spec : @roles.Spec) -> Unit {
  for tick = 0U; ; tick = tick + 1U {
    let name = progress(spec.role, tick)
    guard set_name(@utf8.encode(name + "\u0000")) == 0 else {
      fail("fixture progress unavailable")
    }
    @async.sleep(1000)
  }
}
