///|
#custom.command(name="network", dir="sbin", kind="service", summary="Run the network controller", profiles=["production", "development", "maintenance"])
pub async fn network_command(_args : Array[String]) -> Int32 {
  @roles.enter_named(Network)
  run_controller(_ => ())
  0
}
