///|
#custom.command(name="dhcpd", dir="sbin", kind="service", summary="Run the DHCP service", profiles=["production", "development", "maintenance"])
pub async fn dhcp_command(args : Array[String]) -> Int32 {
  @roles.enter_named(Dhcp)
  run(["dhcpd", ..args])
  0
}
