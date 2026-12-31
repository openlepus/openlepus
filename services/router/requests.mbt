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
pub async fn[T] Inbox::confirming(self : Inbox[T]) -> Bool {
  @fs.exists(self.confirmation)
}

///|
/// An observation can arrive before the controller has removed its inbox.
/// A published trial takes precedence over the original apply request.
async fn[T] Inbox::queued(
  self : Inbox[T],
  deadline : Int32,
) -> @model.TrialAction? {
  if deadline > 0 {
    if self.confirming() {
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
/// Keep the optional correlation ID inside the same atomic private record.
/// Legacy requests have no prefix. A tag never replaces either ownership
/// check, and is never copied into durable settings or active status.
fn tagged(body : String, operation : String?) -> String {
  if operation is Some(id) && @model.journal_id_valid(id) {
    id + "\n" + body
  } else {
    body
  }
}

///|
fn untagged(text : String) -> (String?, String) {
  if text.split_once("\n") is Some((id, body)) &&
    @model.journal_id_valid(id.to_owned()) {
    (Some(id.to_owned()), body.to_owned())
  } else {
    (None, text)
  }
}

///|
async fn[T] Inbox::submit(
  self : Inbox[T],
  settings : T,
  generation : String,
  operation~ : String? = None,
) -> Unit {
  submit_owned(self.path, generation, (self.encode)(settings), operation)
}

///|
/// A confirmation may target a trial whose identity and deadline survive
/// takeover. Fence both inbox slots independently of the trial token.
async fn submit_owned(
  path : String,
  generation : String,
  payload : String,
  operation : String?,
) -> Unit {
  replace(
    path,
    generation + "\n" + tagged(payload, operation),
    permission=0o600,
  )
}

///|
async fn[T] Inbox::read_owned(self : Inbox[T], path : String) -> String? {
  let request = @fs.read_text(path)
  guard request.split_once("\n") is Some((owner, body)) &&
    owner.to_owned() == self.generation() else {
    @fs.remove(path)
    return None
  }
  Some(body.to_owned())
}

///|
pub async fn[T] Inbox::request(
  self : Inbox[T],
  operation~ : (String?) -> Unit = _ => (),
) -> T? {
  guard self.pending() else { return None }
  guard self.read_owned(self.path) is Some(body) else { return None }
  let (id, payload) = untagged(body)
  let value = (self.decode)(payload) catch {
    _ => {
      // Never let a malformed record kill the controller or block later trials.
      self.finish()
      return None
    }
  }
  operation(id)
  Some(value)
}

///|
pub async fn[T] Inbox::finish(self : Inbox[T]) -> Unit {
  @fs.remove(self.path)
}

///|
/// A valid request occupies its slot until the controller publishes the
/// result. Invalid tokens cannot reserve a later trial or report an ID.
pub async fn[T] Inbox::read_confirmation(
  self : Inbox[T],
  trial_id : String,
  deadline : Int32,
  operation~ : (String?) -> Unit = _ => (),
) -> Bool {
  guard self.confirming() else { return false }
  guard self.read_owned(self.confirmation) is Some(token) else { return false }
  let (id, payload) = untagged(token)
  let ack = Some(@model.Confirmation::decode(payload)) catch { _ => None }
  guard ack is Some(ack) && ack.matches(Some(trial_id), deadline) else {
    self.finish_confirmation()
    return false
  }
  operation(id)
  true
}

///|
pub async fn[T] Inbox::finish_confirmation(self : Inbox[T]) -> Unit {
  @fs.remove(self.confirmation)
}
