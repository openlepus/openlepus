///|
/// A command result belongs to the caller; selecting this entry does not
/// authenticate a maintenance session or grant privileges.
#custom.command(name="lsh", dir="bin", kind="command", summary="Open the maintenance shell", profiles=["development", "maintenance"], login=true)
pub async fn command(args : Array[String]) -> Int32 {
  guard args.is_empty() else { return 2 }
  native_login()
  0
}
