///|
/// A numeric endpoint must not resolve a name, select its own port or
/// expand to a wildcard. The adapter chooses the port for its protocol.
///
/// ```mbt check
/// test {
///   assert_eq(@runtime.endpoint("192.0.2.1", 443).to_string(), "192.0.2.1:443")
/// }
/// ```
pub fn endpoint(value : StringView, port : UInt16) -> @socket.Addr raise {
  guard value.length() <= 15 else { fail("invalid IPv4 address") }
  let ip = @socket.IpAddr(value)
  guard ip is Ipv4(raw) &&
    (raw >> 24) is (1..<=223) &&
    raw >> 24 != 127U &&
    ip.to_string()[:] == value else {
    fail("invalid IPv4 address")
  }
  @socket.Addr(ip, port)
}

///|
fn enabled(role : @service.Role, profile : String?) -> Bool {
  match role {
    Dhcp => profile is Some("dhcp" | "native")
    Dns => profile is Some("dns" | "native")
  }
}

///|
/// A slot is accepted only with the independently selected installed layout.
/// This does not replace the caller's role, parent and executable checks.
fn provider_context(
  layout : @roles.Layout?,
  slot : String?,
  medium : String?,
  trial : String?,
) -> Bool {
  let context = @model.BootContext::parse(slot, medium, trial)
  match layout {
    Some(layout) => layout.accepts_boot(context)
    None => context == Some(Direct)
  }
}

///|
/// Check the image and the selected LAN provider before opening a socket.
/// The controller's lab profile is independent of the worker's argv.
pub async fn require_provider(role : @service.Role) -> Unit {
  guard @router.is_router() &&
    enabled(role, @router.prepare_lan_services()) &&
    provider_context(
      @roles.Layout::read(),
      @env.get_env_var("OPENLEPUS_SLOT"),
      @env.get_env_var("OPENLEPUS_BOOT"),
      @env.get_env_var("OPENLEPUS_TRY"),
    ) &&
    @fs.realpath("/proc/1/exe") == "/init" else {
    fail("expected isolated router")
  }
}

///|
/// The clock owner is independent of the LAN service profile. It still runs
/// only with the router role and an admitted boot profile.
pub async fn require_clock_owner() -> Unit {
  guard @router.is_router() &&
    provider_context(
      @roles.Layout::read(),
      @env.get_env_var("OPENLEPUS_SLOT"),
      @env.get_env_var("OPENLEPUS_BOOT"),
      @env.get_env_var("OPENLEPUS_TRY"),
    ) &&
    @fs.realpath("/proc/1/exe") == "/init" else {
    fail("expected isolated router")
  }
}

///|
/// Hold the returned descriptor for the whole listener lifetime. Keep the
/// lock on its own inode so replacing the PID or a lease file cannot release it.
pub async fn claim(path : String, owner~ : String) -> @fs.File {
  let lock = @fs.open(
    path,
    mode=ReadWrite,
    create_mode=OpenOrCreate,
    permission=0o600,
  )
  errdefer lock.close()
  guard lock.try_lock(Exclusive) else { fail("\{owner} already owned") }
  lock
}

///|
/// Publish a volatile file under a single owner. Durable state needs its
/// own commit protocol, including syncing the file and its directory.
pub async fn replace(
  path : String,
  contents : String,
  suffix~ : String = ".tmp",
) -> Unit {
  let stage = path + suffix
  @fs.write_text(stage, contents, permission=0o600)
  @fs.rename(stage, path)
}

///|
/// Publish the owning PID before the service acknowledges readiness.
pub async fn publish_pid(
  path : String,
  suffix~ : String = ".tmp",
  newline~ : Bool = false,
) -> Unit {
  let pid = @linux.process_id().to_string()
  replace(path, if newline { pid + "\n" } else { pid }, suffix~)
}
