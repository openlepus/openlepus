///|
pub(all) enum Change {
  Wired(@model.Settings)
  Wireless(@model.WirelessSettings)
  Confirm(@model.NetworkKind, @model.Confirmation)
}

///|
/// Each private inbox pairs its payload type and codecs with one pair of
/// paths. A pending request remains present until the owner publishes status.
struct Inbox[T] {
  path : String
  confirmation : String
  decode : (String) -> T raise
  encode : (T) -> String
}

///|
pub let wired : Inbox[@model.Settings] = {
  path: "/run/trial",
  confirmation: "/run/confirm",
  decode: @model.Settings::decode,
  encode: @model.Settings::encode,
}

///|
pub let wireless : Inbox[@model.WirelessSettings] = {
  path: "/run/wifi/request",
  confirmation: "/run/wifi/confirm",
  decode: @model.WirelessSettings::decode,
  encode: @model.WirelessSettings::encode,
}

///|
/// A kernel UUID names one activation or inbox generation. It grants no
/// access and never contains process identity or configuration data.
pub async fn new_id() -> String {
  let id = @fs.read_text("/proc/sys/kernel/random/uuid").trim().to_owned()
  guard id.length() == 36 else { fail("missing trial identity") }
  id
}

///|
async fn[T] Inbox::generation(self : Inbox[T]) -> String {
  @fs.read_text(self.path + ".owner")
}

///|
async fn[T] Inbox::discard(self : Inbox[T]) -> Unit {
  for file in [self.path, self.confirmation] {
    @fs.remove(file, allow_missing=true)
    @fs.remove(file + ".tmp", allow_missing=true)
  }
}

///|
/// Rotate before accepting work. A late write from a manager that observed
/// the old generation can still land after cleanup, so validate on receipt.
pub async fn[T] Inbox::claim(self : Inbox[T]) -> Bool {
  let existing = @fs.exists(self.path + ".owner")
  self.discard()
  replace(self.path + ".owner", new_id(), permission=0o600)
  existing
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
async fn[T] Inbox::submit(
  self : Inbox[T],
  settings : T,
  generation : String,
) -> Unit {
  replace(
    self.path,
    generation + "\n" + (self.encode)(settings),
    permission=0o600,
  )
}

///|
pub async fn[T] Inbox::request(self : Inbox[T]) -> T? {
  guard self.pending() else { return None }
  let request = @fs.read_text(self.path)
  guard request.split_once("\n") is Some((owner, body)) &&
    owner.to_owned() == self.generation() else {
    self.finish()
    return None
  }
  Some((self.decode)(body.to_owned())) catch {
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
  trial_id : String,
  deadline : Int32,
) -> Bool {
  guard @fs.exists(self.confirmation) else { return false }
  let token = @fs.read_text(self.confirmation)
  @fs.remove(self.confirmation)
  let ack = @model.Confirmation::decode(token) catch { _ => return false }
  ack.matches(Some(trial_id), deadline)
}
