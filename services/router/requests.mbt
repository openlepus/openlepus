///|
pub(all) enum Change {
  Wired(@model.Settings)
  Wireless(@model.WirelessSettings)
  Confirm(@model.NetworkKind, deadline~ : Int32)
}

///|
/// Each private inbox pairs its payload type and codecs with one pair of
/// paths. A pending request remains present until the owner publishes status.
struct Inbox[T] {
  path : String
  confirmation : String
  decode : (String) -> T raise
  encode : (T) -> String
  token : (T, Int32) -> String
}

///|
pub let wired : Inbox[@model.Settings] = {
  path: "/run/trial",
  confirmation: "/run/confirm",
  decode: @model.Settings::decode,
  encode: @model.Settings::encode,
  token: (settings, deadline) => settings.lan + " " + deadline.to_string(),
}

///|
pub let wireless : Inbox[@model.WirelessSettings] = {
  path: "/run/wifi/request",
  confirmation: "/run/wifi/confirm",
  decode: @model.WirelessSettings::decode,
  encode: @model.WirelessSettings::encode,
  token: (_, deadline) => wireless_token(deadline),
}

///|
/// The manager only needs public status to acknowledge a wireless trial.
fn wireless_token(deadline : Int32) -> String {
  deadline.to_string()
}

///|
pub async fn[T] Inbox::pending(self : Inbox[T]) -> Bool {
  @fs.exists(self.path)
}

///|
/// An observation can arrive before the controller has removed its inbox.
/// A published trial takes precedence over the original apply request.
async fn[T] Inbox::queued(
  self : Inbox[T],
  deadline : Int32,
) -> @model.TrialAction? {
  if deadline > 0 {
    if @fs.exists(self.confirmation) {
      Some(Confirm)
    } else {
      None
    }
  } else if self.pending() {
    Some(Apply)
  } else {
    None
  }
}

///|
async fn[T] Inbox::submit(self : Inbox[T], settings : T) -> Unit {
  replace(self.path, (self.encode)(settings), permission=0o600)
}

///|
pub async fn[T] Inbox::request(self : Inbox[T]) -> T? {
  guard self.pending() else { return None }
  let body = @fs.read_text(self.path)
  Some((self.decode)(body)) catch {
    _ => {
      // Never let a malformed record kill the controller or block later trials.
      self.finish()
      None
    }
  }
}

///|
pub async fn[T] Inbox::finish(self : Inbox[T]) -> Unit {
  @fs.remove(self.path)
}

///|
pub async fn[T] Inbox::take_confirmation(
  self : Inbox[T],
  active : T,
  deadline : Int32,
) -> Bool {
  guard @fs.exists(self.confirmation) else { return false }
  let token = @fs.read_text(self.confirmation)
  @fs.remove(self.confirmation)
  deadline > 0 && token == (self.token)(active, deadline)
}
