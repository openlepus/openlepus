///|
/// Match PID 1's restart schedule. Ten seconds of service resets the delay.
fn retry(previous : Int32, lifetime : Int64) -> Int32 {
  if lifetime >= 10000L {
    2000
  } else {
    (previous * 2).clamp(min=2000, max=8000)
  }
}

///|
/// run waits for this exact foreground child, including when cancellation
/// kills it. Never hand a fixture PID 1's serial console as input.
async fn child(spec : @roles.Spec) -> Unit {
  @process.run(
    spec.executable,
    [spec.role.argument()],
    stdin=Empty,
    cancel_handler=@process.hard_cancel(),
  )
  |> ignore
}

///|
/// Keep one immutable launch plan and one foreground child per task.
async fn supervise(
  spec : @roles.Spec,
  run_child~ : async (@roles.Spec) -> Unit = child,
  wait~ : async (Int32) -> Unit = ms => @async.sleep(ms),
) -> Unit {
  let mut delay = 0
  for ;; {
    let start = @async.now()
    let lifetime = try {
      run_child(spec)
      @async.now() - start
    } catch {
      err if @async.is_being_cancelled() => raise err
      _ => 0L
    }
    delay = retry(delay, lifetime)
    wait(delay)
  }
}

///|
pub async fn run(spec : @roles.Spec) -> Unit {
  guard spec.role == Network else { fail("controller required") }
  if spec.layout.direct_workers() {
    let fixtures = Fixtures::new("/run/sm-action", intent => {
      intent.publish(spec)
    })
    fixtures.clear()
    @network.run_controller(
      _ => fixtures.enable(),
      on_tick=Some(() => fixtures.poll()),
    )
  } else {
    @network.run_controller(group => {
      group.spawn_bg(() => supervise(spec.layout.spec(Dhcp)))
      group.spawn_bg(() => supervise(spec.layout.spec(Dns)))
    })
  }
}
