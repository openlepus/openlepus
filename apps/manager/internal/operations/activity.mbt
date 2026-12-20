///|
/// History describes a request. Neither its identifier nor a missing log
/// is an authorization decision, a trial token or proof of completion.
let manager_log : @journal.Writer = @journal.Writer(Manager)

///|
pub async fn serve_history() -> Unit {
  manager_log.serve()
}

///|
priv struct Activity {
  subject : @model.EventSubject
  operation : String?
  mut last : @model.EventKind?
}

///|
async fn activity(subject : @model.EventSubject) -> Activity {
  let operation = Some(@router.new_id()) catch {
    err if @async.is_being_cancelled() => raise err
    _ => None
  }
  let current : Activity = { subject, operation, last: None, }
  current.record(Checking)
  current
}

///|
/// The existing maintenance feed carries percentages. Record the transition
/// into a write once, keeping space for verification and the final outcome.
fn Activity::record(self : Activity, kind : @model.EventKind) -> Unit {
  if self.last != Some(kind) {
    self.last = Some(kind)
    manager_log.record(self.subject, kind, operation=self.operation)
  }
}

///|
/// A network request can be accepted before the controller commits it.
/// Only a successful boot-slot confirmation reports Confirmed here.
#derive(Eq, Debug)
pub(all) enum Decision {
  Accepted(@ui.Message)
  Confirmed
  Restarting
  Resetting
  Forbidden
  Conflict(@ui.Message)
  Invalid(@ui.Message)
  Unavailable(@ui.Message)
  Failed(@ui.Message)
}

///|
pub(all) struct Receipt {
  operation : String?
  decision : Decision
}

///|
/// Cancellation belongs to the caller. Other errors leave a public receipt
/// for the initiator without exposing the underlying error.
async fn Activity::attempt(
  self : Activity,
  failure : @ui.Message,
  run : async () -> Decision,
) -> Receipt {
  let decision = run() catch {
    err if @async.is_being_cancelled() => raise err
    _ => Failed(failure)
  }
  self.record(
    match decision {
      Accepted(_) => Accepted
      Confirmed => Confirmed
      Restarting | Resetting => Restarting
      Forbidden | Conflict(_) | Invalid(_) | Unavailable(_) => Rejected
      Failed(_) => Failed
    },
  )
  { operation: self.operation, decision, }
}

///|
fn Activity::progress(self : Activity, stage : @model.Maintenance) -> Unit {
  match stage {
    Idle => ()
    Receiving => self.record(Receiving)
    Verifying => self.record(Verifying)
    Writing(..) => self.record(Writing)
    Confirming => self.record(Saving)
    Restarting => self.record(Restarting)
    Resetting => self.record(Applying)
  }
}
