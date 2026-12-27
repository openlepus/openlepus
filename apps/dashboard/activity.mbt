///|
/// Keep the last received window separate from the one being read. Both
/// have the same bounds as the producer. History never publishes a sample.
priv struct ActivityView {
  mut open : Bool
  mut available : Bool
  mut reset : Bool
  mut filter : ActivityFilter
  mut current : @model.Journal?
  mut shown : @model.Journal?
}

///|
#derive(Eq)
priv enum ActivityFilter {
  All
  Network
  System
}

///|
let activity : ActivityView = {
  open: false,
  available: false,
  reset: false,
  filter: All,
  current: None,
  shown: None,
}

///|
fn windows(journal : @model.Journal?) -> Array[@model.JournalWindow] {
  guard journal is Some(j) else { return [] }
  let result = []
  if j.manager is Some(w) {
    result.push(w)
  }
  if j.network is Some(w) {
    result.push(w)
  }
  result
}

///|
/// Merge by uptime. A writer's sequence is authoritative within one second.
/// For a simultaneous handoff, put acceptance before controller execution.
fn timeline(journal : @model.Journal?) -> Array[@model.JournalEntry] {
  let rows = []
  for w in windows(journal) {
    rows.append(w.entries)
  }
  rows.mut_view().stable_sort_by((a, b) => a.last.compare(b.last))
  rows
}

///|
fn editor_for(subject : @model.EventSubject) -> @ui.Editor? {
  match subject {
    Wired => Some(Wired)
    Wireless => Some(Wireless)
    Update | SystemConfirm | Restart | Reset => Some(System)
    Service(_) => None
  }
}

///|
fn ActivityFilter::includes(
  self : ActivityFilter,
  row : @model.JournalEntry,
) -> Bool {
  match self {
    All => true
    Network => editor_for(row.subject) != Some(System)
    System => editor_for(row.subject) == Some(System)
  }
}

///|
fn activity_old() -> Bool {
  let sources = windows(activity.current)
  !activity.available || sources.length() < 2 || sources.any(w => w.stale)
}

///|
fn keep_last(
  window : @model.JournalWindow?,
  prior : @model.JournalWindow?,
) -> @model.JournalWindow? {
  if window is None && prior is Some(old) {
    Some({ ..old, stale: true, })
  } else {
    window
  }
}

///|
fn receive_activity(value : @model.Journal?) -> Unit {
  activity.available = value is Some(_)
  if value is Some(_) {
    let previous = windows(activity.current)
    let current = windows(value)
    let reboot = current.any(w => previous.any(p => p.boot != w.boot))
    if reboot ||
      current.any(w => {
        previous.any(p => w.writer == p.writer && w.generation != p.generation)
      }) {
      activity.reset = true
      activity.shown = None
      if reboot {
        operations.clear()
      }
    }
    // Keep a missing writer's identity and mark its last window stale.
    // Otherwise a restart after a read failure looks like a continuous stream.
    activity.current = match (value, activity.current) {
      (Some(next), Some(old)) if !reboot =>
        Some({
          manager: keep_last(next.manager, old.manager),
          network: keep_last(next.network, old.network),
        })
      _ => value
    }
  }
  render_operations()
  if activity.open {
    render_history(false)
  }
}

///|
fn watch_activity() -> Unit {
  guard active.val is Some(client) else { return }
  let watching = activity.open || !expanded.is_empty()
  if !watching {
    activity.available = false
    attr(Status, "data-progress", "false")
  }
  client.watch_history(watching)
  render_operations()
}

///|
fn show_activity(open : Bool) -> Unit {
  activity.open = open
  if !open {
    activity.reset = false
  }
  watch_activity()
  if open {
    render_history(false)
  }
}

///|
fn filter_activity(filter : ActivityFilter) -> Unit {
  activity.filter = filter
  attr(ActivityAll, "aria-pressed", (filter == All).to_string())
  attr(ActivityNetwork, "aria-pressed", (filter == Network).to_string())
  attr(ActivitySystem, "aria-pressed", (filter == System).to_string())
  render_history(true)
}

///|
fn bind_activity() -> Unit {
  if has(ActivityAll) {
    on_click(ActivityAll, () => filter_activity(All))
    on_click(ActivityNetwork, () => filter_activity(Network))
    on_click(ActivitySystem, () => filter_activity(System))
    on_click(ActivityMore, () => render_history(true))
  }
  watch_activity()
}

///|
fn scrolled(id : String, reset : Bool) -> Bool {
  let node = @browser.by_id(id)
  if reset {
    node.scroll_to(0)
  }
  node.scroll_top() > 0
}

///|
fn step_text(row : @model.JournalEntry) -> String {
  let label = tr(ActivityStep(row.kind))
  if row.count == 1 {
    label
  } else {
    label + " ×" + local_count(row.count.to_string())
  }
}

///|
fn row_state(list : String, index : Int32, state : String) -> Unit {
  @browser.by_id(list).child(index).set_attr("data-state", state)
}

///|
fn event_state(kind : @model.EventKind) -> String {
  match kind.severity() {
    Info => "info"
    Warning => "warning"
    Error => "error"
  }
}

///|
fn render_history(reveal : Bool, translate~ : Bool = false) -> Unit {
  let list = @ui.Element::ActivityRows.id()
  let filter = activity.filter
  let rows = timeline(activity.current).filter(row => filter.includes(row))
  let notes = []
  if activity.reset {
    notes.push(tr(ActivityReset))
  }
  if !activity.available {
    notes.push(tr(ActivityUnavailable))
  } else if activity_old() {
    notes.push(tr(ActivityOld))
  }
  if windows(activity.current).any(w => {
      w.evicted > 0 || w.dropped > 0 || w.failures > 0
    }) {
    notes.push(tr(ActivityGap))
  }
  if rows.is_empty() && activity.available {
    notes.push(tr(ActivityEmpty))
  }
  text(ActivityStatus, notes.join(" · "))
  if scrolled(list, reveal || activity.shown is None) {
    if translate {
      draw_history(timeline(activity.shown).filter(row => filter.includes(row)))
    }
    let previous = windows(activity.shown)
    let mut changed = 0
    for w in windows(activity.current) {
      let old = previous.iter().find_first(p => p.writer == w.writer)
      for row in w.entries {
        if filter.includes(row) && !(old is Some(p) && p.entries.contains(row)) {
          changed += 1
        }
      }
    }
    text(
      ActivityMore,
      if changed > 0 {
        tr(ActivityMore) + " (" + local_count(changed.to_string()) + ")"
      } else {
        ""
      },
    )
    return
  }
  text(ActivityMore, "")
  activity.shown = activity.current
  draw_history(rows)
}

///|
fn draw_history(rows : Array[@model.JournalEntry]) -> Unit {
  let list = @ui.Element::ActivityRows.id()
  for i in 0..<rows.length() {
    let row = rows[rows.length() - 1 - i]
    let time = if row.first == row.last {
      duration(row.last)
    } else {
      duration(row.first) + " – " + duration(row.last)
    }
    write_row(
      list,
      @ui.Element::ActivityRow.id(),
      i,
      tr(ActivitySubject(row.subject)),
      time,
      step_text(row),
      tr(ActivityLevel(row.kind.severity())),
    )
    row_state(list, i, event_state(row.kind))
  }
  trim_rows(list, rows.length())
}
