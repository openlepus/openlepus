///|
#custom.command(name="manager", dir="sbin", kind="service", summary="Run the control plane", profiles=["production", "development", "maintenance"])
pub async fn manager_command(_args : Array[String]) -> Int32 {
  @roles.enter_named(Manager)
  run()
  0
}
