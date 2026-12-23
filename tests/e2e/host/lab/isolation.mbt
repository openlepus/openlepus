///|
pub async fn isolated(
  timeout~ : Int32 = 75000,
  run : async (@async.TaskGroup, String) -> Unit,
) -> Unit {
  let dir = @fs.tmpdir(prefix="openlepus-guest-")
  defer @async.protect_from_cancel(() => @fs.remove(dir, recursive=true))
  @async.with_timeout(timeout, () => {
    @async.with_task_group(group => run(group, dir))
  })
}
