///|
/// The management process serializes changes that share the running system.
/// The controller remains the sole owner of the active and confirmed settings.
let writing : Ref[Bool] = Ref(false)

///|
pub async fn[T] with_change(busy : T, work : async () -> T) -> T {
  guard !writing.val else { return busy }
  writing.val = true
  defer {
    writing.val = false
  }
  work()
}

///|
pub async fn restarting() -> Bool {
  @fs.exists("/run/restarting")
}

///|
pub async fn restart() -> Unit {
  replace("/run/restarting", "yes")
}
