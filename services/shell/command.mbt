///|
/// The caller selects the command. PID 1 and terminal checks guard console entry.
#custom.command(name="lsh", dir="bin", kind="command", summary="Open the maintenance shell", profiles=["development", "maintenance"], login=true)
pub async fn command(args : Array[String]) -> Int32 {
  guard args.is_empty() else { return 2 }
  open_console()
  0
}
