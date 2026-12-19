///|
#custom.command(name="dnsd", dir="sbin", kind="service", summary="Run the DNS service", profiles=["production", "development", "maintenance"])
pub async fn dns_command(args : Array[String]) -> Int32 {
  @roles.enter_named(Dns)
  run(["dnsd", ..args])
  0
}
