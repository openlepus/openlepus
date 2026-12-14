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
async fn reachable(ip : String) -> Bool {
  let result = @process.run(
    "/bin/busybox",
    ["ping", "-q", "-c1", "-W1", ip],
    stdout=Collect,
    stderr=Collect,
  )
  result.exit_code == 0
}

///|
async fn monitor(gateway : () -> String) -> Unit {
  for ;; {
    @router.publish(Link(reachable(gateway())))
    @async.sleep(2000)
  }
}

///|
async fn main {
  guard @fs.realpath("/proc/1/exe") == "/init" &&
    @fs.realpath("/proc/self/exe") == "/lab" else {
    fail("lab guest required")
  }
  match @env.args().get(1) {
    Some("bound" | "renew") => bound()
    Some(_) => ()
    None => {
      busy(["ip", "link", "set", "lo", "up"])
      match @env.get_env_var("OPENLEPUS_ROLE") {
        Some("upstream") => upstream()
        Some("client") => client()
        Some("router") => router()
        _ => fail("missing role")
      }
    }
  }
}
