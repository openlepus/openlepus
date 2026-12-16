///|
/// Only the direct-worker experiments use this control. PID 1 owns
/// every child and its retries. The controller never sends a PID.
priv struct Fixtures {
  path : String
  publish : (@roles.Intent) -> Bool
  mut dhcp_generation : Int64
}

///|
fn Fixtures::new(path : String, publish : (@roles.Intent) -> Bool) -> Fixtures {
  { path, publish, dhcp_generation: 0L, }
}

///|
/// Do not replay an action from a previous controller session.
async fn Fixtures::clear(self : Fixtures) -> Unit {
  @fs.remove(self.path, allow_missing=true)
  @fs.remove(self.path + ".tmp", allow_missing=true)
}

///|
/// Both workers depend on wired readiness. A publication failure ends
/// the whole session so PID 1 retires any partially enabled pair.
fn Fixtures::enable(self : Fixtures) -> Unit raise {
  guard self.dhcp_generation == 0L else { fail("fixtures already started") }
  for role in [@roles.Dhcp, Dns] {
    guard (self.publish)({ role, subnet: Lan, generation: 1L, enabled: true, }) else {
      fail("fixture intent failed")
    }
  }
  self.dhcp_generation = 1L
}

///|
/// The observer atomically renames one root-owned file into place.
/// Bound reads by the longest token including its terminating LF.
async fn Fixtures::poll(self : Fixtures) -> Unit {
  guard self.dhcp_generation > 0L && @fs.exists(self.path) else { return }
  let action = {
    defer @fs.remove(self.path)
    guard @fs.kind(self.path, follow_symlink=false) == Regular else { return }
    let file = @fs.open(self.path, mode=ReadOnly)
    defer file.close()
    let size = file.size()
    guard size is (1L..<=13L) else { return }
    file.read_exactly(size.to_int())
  }
  let current = self.dhcp_generation
  let (generation, enabled) = match action {
    b"disable-dhcp\n" => (current + 1L, false)
    b"enable-dhcp\n" | b"change-dhcp\n" => (current + 1L, true)
    // Inject an old enable without advancing the controller's intent.
    b"stale-dhcp\n" if current > 1L => (current - 1L, true)
    _ => return
  }
  guard generation > 0L &&
    (self.publish)({ role: Dhcp, subnet: Lan, generation, enabled, }) else {
    fail("fixture intent failed")
  }
  if generation > current {
    self.dhcp_generation = generation
  }
}
