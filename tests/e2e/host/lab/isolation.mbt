///|
/// Emit only source locations and static case labels, never guest arguments.
#callsite(autofill(loc))
pub fn timer(label : String, loc~ : SourceLoc) -> () -> Unit {
  let start = @async.now()
  fn() {
    if @env.get_env_var("GITHUB_ACTIONS") == Some("true") {
      println("e2e-ms \{@async.now() - start} \{label} \{loc}")
    }
  }
}

///|
#callsite(autofill(loc))
pub async fn isolated(
  loc~ : SourceLoc,
  timeout~ : Int32 = 75000,
  run : async (@async.TaskGroup, String) -> Unit,
) -> Unit {
  let finish = timer("isolated", loc~)
  defer finish()
  let dir = @fs.tmpdir(prefix="openlepus-guest-")
  defer @async.protect_from_cancel(() => @fs.remove(dir, recursive=true))
  @async.with_timeout(timeout, () => {
    @async.with_task_group(group => run(group, dir))
  })
}
