///|
async fn wait(value : @js.Any) -> @js.Any {
  let promise : @js.Promise[@js.Any] = value.cast()
  promise.wait()
}

///|
async fn fixture(name : String) -> @js.Any {
  wait(
    @global.dynamic_import(
      @env.get_env_var("OPENLEPUS_ROOT").unwrap() +
      "/tests/e2e/" +
      name +
      ".mjs",
    ),
  )
}

///|
async fn run(scenario : String, dir : String, context : @js.Any) -> Unit {
  match scenario {
    "wan" => ignore(wait(fixture("uplink")._call("wanLease", [context])))
    "interrupted" =>
      ignore(wait(fixture("controller")._call("interruptedTrials", [context])))
    "services" =>
      ignore(wait(fixture("controller")._call("serviceReadiness", [context])))
    "absent" | "unknown" => inventory(context, dir, scenario == "absent")
    "read-only" | "offline" => wired(context, dir, scenario == "read-only")
    "storage" | "isolated" => connected(context, dir, scenario == "storage")
    _ => fail("Unknown routing scenario " + scenario + " in " + dir)
  }
}

///|
async fn main {
  guard @env.args() is [.., scenario, dir, timeout] else {
    fail("Use moon test routing")
  }
  let hooks : Array[@js.Any] = []
  let abort = @js.new(@js.global_this()["AbortController"], [])
  let context = @js.from_entries([
    ("after", @js.from_fn1(fn(callback : @js.Any) { hooks.push(callback) })),
    ("signal", abort["signal"]),
    (
      "diagnostic",
      @js.from_fn1(fn(value : @js.Any) { println(value.to_string()) }),
    ),
  ])
  let mut failure : Error? = None
  @async.with_timeout(@string.parse_int(timeout), () => {
    run(scenario, dir, context)
  }) catch {
    err => {
      failure = Some(err)
      ignore(abort._call("abort", []))
    }
  }
  for callback in hooks.rev() {
    try {
      let result = @js.try_sync(() => callback._invoke([]))
      if !@js.is_undefined(result) &&
        !@js.is_null(result) &&
        !@js.is_undefined(result["then"]) {
        ignore(wait(result))
      }
    } catch {
      err => if failure is None { failure = Some(err) }
    }
  }
  if failure is Some(err) {
    raise err
  }
}
