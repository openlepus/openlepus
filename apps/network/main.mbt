///|
async fn busy(args : Array[String]) -> Unit {
  @process.run("/bin/busybox", args, accepted_exit_code=c => c == 0) |> ignore
}

///|
async fn address(dev : String, ip : String) -> Unit {
  busy(["ip", "addr", "add", ip, "dev", dev])
  busy(["ip", "link", "set", dev, "up"])
}

///|
async fn uptime() -> Int32 {
  let seconds = @metrics.uptime_seconds()
  // The published deadline is an Int32, including the confirmation window.
  guard seconds <= (2147483647 - @model.NETWORK_TRIAL_SECONDS).to_uint64() else {
    fail("network deadline out of range")
  }
  seconds.to_int()
}

///|
async fn ping(ip : String) -> @model.Reachability {
  // Gateway status has whole-second timestamps and does not expose RTT.
  // Reduce idle wakeups without changing the interactive ping interval.
  ping_with(ip, @icmp.probe_for_monitor)
}

///|
/// A failed socket or send cannot establish that a transmitted probe timed out.
async fn ping_with(
  ip : String,
  probe : async (String) -> @icmp.ProbeResult,
) -> @model.Reachability {
  let result = probe(ip) catch {
    err if @async.is_being_cancelled() => raise err
    _ => return Unverified
  }
  match result {
    Reply(_) => Reply
    NoReply => NoReply
  }
}

///|
async fn monitor(gateway : () -> String?) -> Unit {
  for ;; {
    // A missing clock or a failed publication lets the previous reading
    // expire. Neither failure should take the controller down.
    probe_gateway(gateway) catch {
      err if @async.is_being_cancelled() => raise err
      _ => ()
    }
    @async.sleep(2000)
  }
}

///|
async fn probe_gateway(gateway : () -> String?) -> Unit {
  guard gateway() is Some(target) else { return }
  // The ICMP adapter allows two seconds for the reply; leave time for it to
  // return NoReply rather than cancelling at the same deadline.
  let result = @async.with_timeout(2500, () => ping(target)) catch {
    err if @async.is_being_cancelled() => raise err
    _ => Unverified
  }
  // The reader checks the target again when assembling active settings.
  if Some(target) == gateway() {
    let at = @metrics.uptime_seconds()
    @router.publish(Gateway({ target, at, result, }))
  }
}

///|
/// Only the installed image may use firmware slot markers. Other layouts
/// keep the direct-boot behavior; recovery remains a distinct boot context.
fn controller_boot_context(
  layout : @roles.Layout?,
  slot : String?,
  medium : String?,
  trial : String?,
) -> @model.BootContext? {
  let context = @model.BootContext::parse(slot, medium, trial)
  let accepted = match layout {
    Some(layout) => layout.accepts_boot(context)
    None => context == Some(Direct)
  }
  if accepted {
    context
  } else {
    None
  }
}

///|
/// The experimental entry validates the executable, parent and exclusive
/// role before this controller can claim any configuration inbox.
pub async fn run_controller(
  on_ready : (@async.TaskGroup) -> Unit raise,
  on_tick~ : (async () -> Unit)? = None,
) -> Unit {
  guard @fs.realpath("/proc/1/exe") == "/init" && @router.is_router() else {
    fail("wired guest required")
  }
  guard controller_boot_context(
      @roles.Layout::read(),
      @env.get_env_var("OPENLEPUS_SLOT"),
      @env.get_env_var("OPENLEPUS_BOOT"),
      @env.get_env_var("OPENLEPUS_TRY"),
    )
    is Some(context) else {
    fail("unsupported controller boot context")
  }
  let board = match context {
    Direct => device_board()
    Installed(_, _, _) | EfiRecovery => installed_board(context)
  }
  router(board, on_ready~, on_tick~)
}

///|
/// A device serves only the router.
pub async fn run_device() -> Unit {
  guard @fs.realpath("/proc/1/exe") == "/init" &&
    @fs.realpath("/proc/self/exe") == "/network" &&
    @router.is_router() else {
    fail("wired guest required")
  }
  guard @env.args().length() == 1 &&
    @env.get_env_var("OPENLEPUS_WAN_CLIENT_ID") is None &&
    @env.get_env_var("OPENLEPUS_WAN_INTERFACE") is None else {
    fail("unexpected wired invocation")
  }
  router(device_board())
}

///|
/// Run the lab router, isolated peers or their DHCP lease callback.
pub async fn run_lab() -> Unit {
  guard @fs.realpath("/proc/1/exe") == "/init" &&
    @fs.realpath("/proc/self/exe") == "/lab" else {
    fail("lab guest required")
  }
  guard @env.get_env_var("OPENLEPUS_WAN_CLIENT_ID") is None &&
    @env.get_env_var("OPENLEPUS_WAN_INTERFACE") is None else {
    fail("retired WAN callback")
  }
  match @env.args().get(1) {
    Some(event) if verification() &&
      @env.get_env_var("OPENLEPUS_ROLE") == Some("rescue-client") =>
      rescue_callback(event)
    Some("bound" | "renew") => bound()
    Some(_) => ()
    None => {
      let measure = @env.get_env_var("OPENLEPUS_FORWARDING") == Some("1") &&
        @env.get_env_var("OPENLEPUS_STATION") == Some("verify") &&
        @env.get_env_var("OPENLEPUS_SLOT") is None
      match @env.get_env_var("OPENLEPUS_ROLE") {
        Some("probe-server") if verification() => run_probe(server=true)
        Some("probe-client") if verification() => run_probe(server=false)
        Some("rescue-client") if verification() => run_rescue_client()
        Some("upstream") if measure => forwarding_upstream()
        Some("client") if measure => forwarding_client()
        Some("upstream") => upstream()
        Some("client") => client()
        Some("lease") => lease_client()
        Some("router") => router(lab_board())
        _ => fail("missing role")
      }
    }
  }
}
