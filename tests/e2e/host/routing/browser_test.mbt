///|
/// Native owns test selection, temporary storage and the outer deadline.
/// Browser scenarios use the Playwright backend, with a separate process
/// per case to keep guest identities and browser state isolated.
async fn browser(scenario : String, timeout~ : Int32 = 480000) -> Unit {
  slot.acquire()
  defer slot.release()
  ignore(profile())
  let dir = @fs.tmpdir(prefix="openlepus-routing-")
  defer @async.protect_from_cancel(() => @fs.remove(dir, recursive=true))
  @async.with_timeout(timeout + 60000, () => {
    ignore(
      @process.run(
        "moon",
        [
          "-C", "tests/e2e/host", "build", "shared", "--target", "js", "--deny-warn",
          "--quiet",
        ],
        cwd=@lab.root,
        stdout=Collect,
        accepted_exit_code=c => c == 0,
      ),
    )
    if scenario == "isolated" {
      ignore(
        @process.run(
          "moon",
          ["-C", "tests/e2e/browser", "build", "routing/probe", "--deny-warn"],
          cwd=@lab.root,
          accepted_exit_code=c => c == 0,
        ),
      )
    }
    ignore(
      @process.run(
        "moon",
        [
          "-C",
          "tests/e2e/browser",
          "run",
          "routing",
          "--target",
          "js",
          "--deny-warn",
          "--",
          scenario,
          dir,
          timeout.to_string(),
        ],
        cwd=@lab.root,
        extra_env={
          "OPENLEPUS_BUILD_DIR": artifact(""),
          "OPENLEPUS_ROOT": @lab.root,
        },
        accepted_exit_code=c => c == 0,
      ),
    )
  })
}

///|
async test "isolated IPv4 routing, HTTPS subscriptions and recoverable settings" {
  browser("isolated", timeout=900000)
}

///|
async test "settings storage faults preserve confirmed records and live diagnosis" {
  browser("storage")
}

///|
async test "wired device keeps management and rolls back a change on read-only storage" {
  browser("read-only")
}

///|
async test "wired device serves both dashboards before its WAN connects" {
  browser("offline")
}

///|
async test "radio inventory with 0 simulated radios preserves wired management" {
  browser("absent")
}

///|
async test "radio inventory with 1 simulated radios preserves wired management" {
  browser("unknown")
}
