///|
async fn isolated(
  timeout~ : Int32 = 75000,
  run : async (@async.TaskGroup, String) -> Unit,
) -> Unit {
  let dir = @fs.tmpdir(prefix="openlepus-lan-")
  defer @async.protect_from_cancel(() => @fs.remove(dir, recursive=true))
  @async.with_timeout(timeout, () => {
    @async.with_task_group(group => run(group, dir))
  })
}

///|
async fn router_args(
  dir : String,
  extra : String,
  reuse~ : Bool = false,
) -> Array[String] {
  let cpus = @env.get_env_var("OPENLEPUS_ROUTER_CPUS").unwrap_or("1")
  guard cpus is ("1" | "2" | "3" | "4") else {
    fail("invalid router CPU count")
  }
  let profile = @lab.profile()
  let services = if profile == "combined" {
    ""
  } else {
    " OPENLEPUS_SERVICES=" + profile
  }
  let args = @lab.qemu(
    @lab.wired_image(dir, image="admin/router.cpio"),
    "OPENLEPUS_ROLE=router OPENLEPUS_STATION=verify " + extra + services,
  )
  args.append(["-smp", cpus])
  @lab.state_disk(args, dir, reuse~)
  args
}
