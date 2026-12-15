///|
/// Only lab_board supplies this adapter. Its commands are absent from the
/// direct device and gated off on installed systems.
priv enum Checkpoint {
  Observe
  Activation
  Rollback
}

///|
fn verification() -> Bool {
  @env.get_env_var("OPENLEPUS_STATION") == Some("verify") &&
  @env.get_env_var("OPENLEPUS_SLOT") is None
}

///|
async fn check_radio_fault() -> Unit {
  if verification() &&
    @fs.exists("/run/radio-fault") &&
    @fs.read_text("/run/radio-fault") == "hold-radio" {
    fail("verification radio interrupted")
  }
}

///|
async fn count_instances(service : Daemon, pids : Array[String]) -> Int32 {
  let mut count = 0
  for pid in pids {
    if (service.matches(pid) catch {
        err if @async.is_being_cancelled() => raise err
        _ => false
      }) {
      count += 1
    }
  }
  count
}

///|
async fn report_instances() -> Unit {
  let pids = @fs.readdir("/proc").filter(entry => {
    pid_number(entry[:]) is Some(_)
  })
  let wired = count_instances(LanDns, pids)
  let radio = count_instances(RadioDns, pids)
  let proxy = count_instances(Proxy, pids)
  let ap = count_instances(access_point, pids)
  let station = count_instances(station_client, pids)
  println(
    "owner: lan-dns=\{wired} radio-dns=\{radio} proxy=\{proxy} ap=\{ap} station=\{station}",
  )
}

///|
async fn lab_control(point : Checkpoint) -> Unit {
  let path = "/run/owner-action"
  guard @fs.exists(path) else { return }
  let action = @fs.read_text(path) catch {
    err if @async.is_being_cancelled() => raise err
    _ => return
  }
  let name = match (action, point) {
    ("owner-status", Observe) => {
      @fs.remove(path, allow_missing=true)
      report_instances()
      return
    }
    ("hold-activation", Activation) => "activation"
    ("hold-rollback", Rollback) => "rollback"
    _ => return
  }
  @fs.remove(path, allow_missing=true)
  println("owner: \{name} held")
  for ;; {
    @async.sleep(10000)
  }
}
