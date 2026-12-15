///|
/// The management process serializes changes that share the running system.
/// The controller remains the sole owner of the active and confirmed settings.
async fn[T] State::with_change(
  self : State,
  busy : T,
  unavailable~ : T,
  work : async () -> T,
) -> T {
  guard !self.writing else { return busy }
  self.writing = true
  defer {
    self.writing = false
  }
  guard self.controller() == Some(Current) else { return unavailable }
  work()
}

///|
/// Fail closed if a public record is missing or malformed, without treating
/// a storage fault as a loss of controller progress.
async fn State::storage(self : State) -> @model.StorageStatus {
  async fn read(record : Record) -> @model.StorageState {
    @json.from_json(@json.parse(@fs.read_text(self.path(record)))) catch {
      err if @async.is_being_cancelled() => raise err
      _ => Unknown
    }
  }
  { wired: read(WiredStorage), wireless: read(WirelessStorage), }
}

///|
pub async fn storage_allows(confirm : @model.NetworkKind?) -> Bool {
  live.storage().allows(confirm)
}

///|
/// Check the owner after taking the gate. The page may be out of date and
/// writes must also be safe when no browser is subscribed.
pub async fn[T] with_change(
  busy : T,
  unavailable~ : T,
  work : async () -> T,
) -> T {
  live.with_change(busy, unavailable~, work)
}

///|
/// Recheck after a long transfer, before selecting the next boot slot.
pub async fn has_control() -> Bool {
  live.controller() == Some(Current)
}

///|
pub async fn restarting() -> Bool {
  @fs.exists("/run/restarting")
}

///|
pub async fn restart() -> Unit {
  replace("/run/restarting", "yes")
}
