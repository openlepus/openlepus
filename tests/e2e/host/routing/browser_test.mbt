///|
/// Native owns test selection, temporary storage and the outer deadline.
/// Browser scenarios use the Playwright backend, with a separate process
/// per case to keep guest identities and browser state isolated.
#callsite(autofill(loc))
async fn browser(
  scenario : String,
  timeout~ : Int32 = 480000,
  loc~ : SourceLoc,
) -> Unit {
  let release = @lab.reserve(
    if scenario == "wan" {
      Background
    } else {
      Routing
    },
    loc~,
  )
  defer release()
  let finish = @lab.timer("routing/" + scenario)
  defer finish()
  let profile = @lab.profile()
  let dir = @fs.tmpdir(prefix="openlepus-routing-")
  defer @async.protect_from_cancel(() => @fs.remove(dir, recursive=true))
  @async.with_timeout(timeout + 60000, () => {
    @lab.observed(loc~, group => {
      let network : Network = {
        group,
        dir,
        scenario,
        port: "",
        monitor: None,
        guests: {},
        trace: [],
      }
      errdefer (for event in network.trace {
        println("routing timeline " + event)
      })
      defer @async.protect_from_cancel(() => {
        if network.monitor is Some(socket) {
          socket.close()
        }
        for _, guest in network.guests {
          guest.machine.stop()
        }
      })
      network.prepare()
      let pin = network.check_https(true)
      @lab.build_probe()
      @lab.run_browser(
        group,
        [
          "run",
          "routing",
          "--target",
          "js",
          "--deny-warn",
          "--",
          scenario,
          network.port,
          timeout.to_string(),
        ],
        {
          "OPENLEPUS_BUILD_DIR": @lab.artifact(""),
          "OPENLEPUS_PIN": pin,
          "OPENLEPUS_SERVICES": profile,
        },
        (path, body) => {
          guard path == "/routing" else { fail("unknown routing control path") }
          network.dispatch(body)
        },
      )
    })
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
