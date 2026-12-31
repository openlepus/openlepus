///|
/// The manager entry points also support the controller's HTTP child.
/// Only enter_httpd can admit it and return the privilege handoff.
pub fn httpd_requested() -> Bool {
  @env.args() is (["/sbin/httpd", ..] | [_, HTTPD, ..])
}

///|
/// The HTTPS child shares the manager's executable. Resolve the controller's
/// entire command so a WAN callback cannot be mistaken for the service owner.
fn httpd_program(owner : Array[String], read : () -> Layout?) -> String? {
  match owner {
    ["/network" | "/lab"] => Some("/router")
    ["/sbin/network"] if read() is Some(Board | Installed) =>
      Some("/sbin/httpd")
    [path, "network"] => {
      guard read() is Some(layout) &&
        !(layout is (Board | Installed)) &&
        path == layout.spec(Network).executable else {
        return None
      }
      Some(layout.spec(Manager).executable)
    }
    _ => None
  }
}

///|
/// Use the same mapping for launch, process identity checks and admission.
pub fn httpd_executable() -> String raise {
  guard httpd_program(@env.args(), Layout::read) is Some(path) else {
    fail("unknown HTTPS owner")
  }
  path
}

///|
fn httpd_address(
  args : Array[String],
  owner : Array[String],
  get : (String) -> String?,
  read : () -> Layout?,
) -> String? {
  let normalized = match args {
    ["/sbin/httpd", address] => ["/sbin/httpd", HTTPD, address]
    ["/sbin/httpd", ..] => return None
    _ => args
  }
  guard normalized is [path, HTTPD, address] &&
    ipv4_argument(address) &&
    get("OPENLEPUS_ROLE") == Some("router") &&
    !has_wan_callback(get) &&
    httpd_program(owner, read) == Some(path) else {
    return None
  }
  Some(address)
}

///|
/// Check both executable identities and the parent before taking the lock.
/// Dropping credentials clears Linux's parent-death signal, so re-arm it
/// after the drop before advertising a live service.
pub fn enter_httpd() -> (String, () -> Unit raise) {
  let parent = parent_pid()
  let args = @env.args()
  guard restricted_root() && matches_image(1, b"/init\x00") else {
    @env.exit(64)
  }
  let layout = Layout::read()
  let address = if layout == Some(NativeLan) {
    guard parent == 1 &&
      args is ["/sbin/lepus", HTTPD] &&
      native_wiring(@env.get_env_var) &&
      @env.get_env_var("OPENLEPUS_ROLE") == Some("router") &&
      !has_wan_callback(@env.get_env_var) &&
      read_boot_context(layout, @env.get_env_var) is Some(_) &&
      claim_sender() &&
      publisher.val is Some(fd) &&
      NativeMessage::receive(fd) is Endpoint(1L, Https, Start(ip)) &&
      ipv4_argument(ip) else {
      @env.exit(64)
    }
    lan_channel.val = Some(fd)
    ip
  } else {
    let command = FixedArray::make(128, b'\x00')
    guard parent > 1 &&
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
    guard httpd_address(args, owner, @env.get_env_var, () => layout) is Some(ip) &&
      matches_image(parent, c_string(owner[0])) else {
      @env.exit(64)
    }
    ip
  }
  guard matches_image(@linux.process_id(), c_string(args[0])) &&
    acquire(b"/run/lepus-httpd.lock\x00") >= 0 &&
    (if parent == 1 {
      follow_parent(parent)
    } else {
      follow_controller(parent)
    }) else {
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
