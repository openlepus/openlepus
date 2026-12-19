///|
#custom.command(name="httpd", dir="sbin", kind="service", summary="Run the HTTPS service", profiles=["production", "development", "maintenance"])
pub async fn http_command(_args : Array[String]) -> Int32 {
  run()
  0
}
