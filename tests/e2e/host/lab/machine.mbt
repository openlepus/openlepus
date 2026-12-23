///|
pub let root : String = @path.Path(@env.current_dir().unwrap() + "/../../..")
  .normalize()
  .to_string()

///|
pub struct Machine {
  child : @process.Process
  mut stopped : Bool
}

///|
pub async fn launch(
  group : @async.TaskGroup,
  program : String,
  args : Array[String],
  stderr~ : @process.ProcessOutput = Inherit,
) -> Machine {
  let child = @process.spawn(
    group,
    program,
    args,
    cwd=root,
    stdin=FeedFromParent,
    stdout=Collect,
    stderr~,
    no_wait=true,
    cancel_handler=@process.hard_cancel(),
  )
  { child, stopped: false, }
}

///|
pub async fn Machine::stop(self : Machine) -> Unit {
  if self.stopped {
    return
  }
  self.stopped = true
  self.child.stdin.close()
  self.child.cancel()
  ignore(self.child.wait())
  self.child.stdout.close()
}

///|
pub async fn Machine::finish(self : Machine, timeout~ : Int32 = 30000) -> Int32 {
  errdefer @async.protect_from_cancel(() => self.stop())
  guard @async.with_timeout_opt(timeout, () => self.child.wait()) is Some(code) else {
    fail("guest deadline exceeded")
  }
  code
}
