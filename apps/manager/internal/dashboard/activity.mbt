///|
/// History describes a request. Neither its identifier nor a missing log
/// is an authorization decision, a trial token or proof of completion.
let manager_log : @journal.Writer = @journal.Writer(Manager)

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
/// Keep the receipt on an execution error so that the initiating browser
/// can still follow this exact operation. Never echo the underlying error.
async fn[T] Activity::attempt(
  self : Activity,
  req : @http.RequestHeader,
  conn : @http.ServerConnection,
  message : @ui.Message,
  run : async () -> T,
) -> T? {
  Some(run()) catch {
    err if @async.is_being_cancelled() => raise err
    _ => {
      self.record(Failed)
      reply(req, conn, 500, message, operation=self.operation)
      None
    }
  }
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
