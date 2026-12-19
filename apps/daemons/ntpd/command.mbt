///|
#custom.command(name="ntpd", dir="sbin", kind="service", summary="Run the time service", profiles=["production", "development", "maintenance"])
pub async fn ntp_command(args : Array[String]) -> Int32 {
  @roles.enter_named(Ntp)
  run(["ntpd", ..args])
  0
}
