///|
let root : String = @path.Path(@env.current_dir().unwrap() + "/../../..")
  .normalize()
  .to_string()

///|
struct Machine {
  child : @process.Process
  mut stopped : Bool
}

///|
async fn launch(
  group : @async.TaskGroup,
  program : String,
  args : Array[String],
) -> Machine {
  let child = @process.spawn(
    group,
    program,
    args,
    cwd=root,
    stdin=FeedFromParent,
    stdout=Collect,
    no_wait=true,
    cancel_handler=@process.hard_cancel(),
  )
  { child, stopped: false, }
}

///|
async fn Machine::stop(self : Machine) -> Unit {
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
async fn Machine::finish(self : Machine, timeout~ : Int32 = 30000) -> Int32 {
  errdefer @async.protect_from_cancel(() => self.stop())
  guard @async.with_timeout_opt(timeout, () => self.child.wait()) is Some(code) else {
    fail("guest deadline exceeded")
  }
  code
}
