///|
/// Local tickets reject superseded replies. Only the server can link an event.
priv struct Follow {
  ticket : Int32
  mut awaiting : Bool
  mut id : String?
}

///|
let operations : Map[@ui.Editor, Follow] = Map([])

///|
let ticket_number : Ref[Int32] = Ref(0)

///|
fn begin_operation(editor : @ui.Editor) -> Int32 {
  ticket_number.val += 1
  operations[editor] = { ticket: ticket_number.val, id: None, awaiting: true, }
  attr(Operation(editor), "data-state", "info")
  text(Operation(editor), tr(SendingAction))
  ticket_number.val
}

///|
fn link_operation(ticket : Int32, id : String) -> Bool {
  for _, follow in operations {
    if follow.ticket == ticket && follow.awaiting {
      follow.awaiting = false
      if @model.journal_id_valid(id) {
        follow.id = Some(id)
      }
      render_operations()
      return true
    }
  }
  false
}

///|
/// A second tab sees the latest device action for this resource, explicitly
/// labelled. Never fill a missing or expired receipt with a different action.
fn related_steps(
  rows : Array[@model.JournalEntry],
  editor : @ui.Editor,
  follow : Follow?,
) -> Array[@model.JournalEntry] {
  let target = match follow {
    Some(follow) => follow.id
    None => {
      let last = rows
        .rev_iter()
        .find_first(r => editor_for(r.subject) == Some(editor))
      guard last is Some(row) else { return [] }
      row.operation
    }
  }
  guard target is Some(_) else { return [] }
  rows.filter(r => {
    r.operation == target && editor_for(r.subject) == Some(editor)
  })
}

///|
/// A confirmation has its own receipt, while rollback belongs to activation.
/// Report later controller evidence separately, never as this request's result.
fn subsequent_step(
  network : @model.JournalWindow?,
  latest : @model.JournalEntry,
) -> @model.JournalEntry? {
  guard network is Some(window) &&
    latest.subject is (Wired | Wireless) &&
    latest.kind is (TrialActive | Saving | SaveFailed | DurabilityUnknown) else {
    return None
  }
  let mut later = None
  for row in window.entries {
    if row.seq <= latest.seq || row.subject != latest.subject {
      continue
    }
    if row.kind is (Applying | TrialActive) {
      break
    }
    if row.operation != latest.operation &&
      row.kind
      is (Saving
      | SaveFailed
      | DurabilityUnknown
      | Confirmed
      | RollingBack
      | RolledBack
      | Failed) {
      later = Some(row)
    }
  }
  later
}

///|
fn render_operations() -> Unit {
  guard !expanded.is_empty() else { return }
  let rows = timeline(activity.current)
  for editor in expanded {
    let follow = operations.get(editor)
    let steps = related_steps(rows, editor, follow)
    let id : @ui.Element = Operation(editor)
    if steps.is_empty() {
      let pending = follow is Some({ awaiting: true, .. })
      let message = if pending &&
        editor == System &&
        readings.sample.get() is Some({ maintenance: Some(stage), .. }) &&
        stage != Idle {
        tr(DeviceActivity) + " · " + locale.get().maintenance_text(stage)
      } else if pending {
        tr(SendingAction)
      } else {
        ""
      }
      text(id, message)
      continue
    }
    let latest = steps[steps.length() - 1]
    let title = tr(ActivitySubject(latest.subject))
    let lines = [
      if follow is None {
        tr(DeviceActivity) + " · " + title
      } else {
        title
      },
    ]
    let later = subsequent_step(activity.current.bind(j => j.network), latest)
    let end = if later is Some(_) && latest.kind == TrialActive {
      steps.length() - 1
    } else {
      steps.length()
    }
    let limit = if later is Some(_) { 3 } else { 4 }
    for i in (end - limit).max(0)..<end {
      lines.push(duration(steps[i].last) + "  " + step_text(steps[i]))
    }
    if later is Some(row) {
      lines.push(
        tr(DeviceActivity) + " · " + duration(row.last) + "  " + step_text(row),
      )
    }
    if activity_old() {
      lines.push(tr(ActivityOld))
    }
    attr(id, "data-state", event_state(later.unwrap_or(latest).kind))
    text(id, lines.join("\n"))
  }
}
