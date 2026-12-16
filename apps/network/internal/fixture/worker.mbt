///|
// Name the current thread directly. A deferred filesystem write can run
// outside the main thread, and procfs ownership can change on a UID drop.
#borrow(name)
extern "C" fn set_name(name : Bytes) -> Int32 = "openlepus_fixture_name"

///|
/// A decimal UInt32 fits in Linux's 15-byte task name, even after "dhcp-".
fn progress(role : @roles.Role, tick : UInt32) -> String raise {
  guard role is (Dhcp | Dns) else { fail("fixture required") }
  role.argument() + "-" + tick.to_string()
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
