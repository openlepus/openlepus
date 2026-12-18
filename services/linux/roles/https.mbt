///|
/// The HTTPS child shares the manager's executable. Resolve the controller's
/// entire command so a WAN callback cannot be mistaken for the service owner.
fn https_program(owner : Array[String], read : () -> Layout?) -> String? {
  match owner {
    ["/network" | "/lab"] => Some("/router")
    [path, "network"] => {
      guard read() is Some(layout) && path == layout.spec(Network).executable else {
        return None
      }
      Some(layout.spec(Manager).executable)
    }
    _ => None
  }
}

///|
/// Use the same mapping for launch, process identity checks and admission.
pub fn https_executable() -> String raise {
  guard https_program(@env.args(), Layout::read) is Some(path) else {
    fail("unknown HTTPS owner")
  }
  path
}

///|
fn https_address(
  args : Array[String],
  owner : Array[String],
  get : (String) -> String?,
  read : () -> Layout?,
) -> String? {
  guard args is [path, "https", address] &&
    ipv4_argument(address) &&
    get("OPENLEPUS_ROLE") == Some("router") &&
    get("OPENLEPUS_WAN_CLIENT_ID") is None &&
    get("OPENLEPUS_WAN_INTERFACE") is None &&
    https_program(owner, read) == Some(path) else {
    return None
  }
  Some(address)
}

///|
/// Check both executable identities and the parent before taking the lock.
/// Dropping credentials clears Linux's parent-death signal, so re-arm it
/// after the drop before advertising a live service.
pub fn enter_https() -> (String, () -> Unit raise) {
  let parent = parent_pid()
  let command = FixedArray::make(128, b'\x00')
  let args = @env.args()
  guard parent > 1 &&
    restricted_root() &&
    matches_image(1, b"/init\x00") &&
    read_command(parent, command, command.length()) is n &&
    n > 1 &&
    n < command.length() &&
    command[n - 1] == b'\x00' else {
    @env.exit(64)
  }
  let owner = @utf8.decode_lossy(Bytes::from_array(command[:n - 1]))
    .split("\u0000")
    .map(v => v.to_owned())
    .to_array()
  guard https_address(args, owner, @env.get_env_var, Layout::read)
    is Some(address) &&
    matches_image(@linux.process_id(), c_string(args[0])) &&
    matches_image(parent, c_string(owner[0])) &&
    acquire(b"/run/lepus-https.lock\x00") >= 0 &&
    follow_controller(parent) else {
    @env.exit(64)
  }
  (
    address,
    () => {
      guard restrict_worker(65534, 65534, parent) else {
        fail("HTTPS privilege drop failed")
      }
    },
  )
}
