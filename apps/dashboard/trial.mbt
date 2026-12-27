///|
/// HTML event handlers are static function references. No editor model or
/// form data needs to be captured by the JavaScript bridge.
fn bind_trial(
  form : @ui.TrialEditor,
  queued~ : (Bool) -> Unit,
  toggle~ : () -> Unit,
  apply~ : () -> Unit,
  confirm~ : () -> Unit,
) -> Unit {
  // A failed apply can leave exactly the same public configuration. The
  // queue still ended, so its transient text must not stay on screen.
  let applying = Ref(false)
  listeners.on_clear(
    readings.controls(
      actions => {
        match form.kind {
          Wired => actions.wired
          Wireless => actions.wireless
        }
      },
      view => {
        if view is Queued(Apply) {
          queued(true)
          applying.val = true
        } else if view != Waiting && applying.val {
          applying.val = false
          queued(false)
        }
        display_trial(form, view)
      },
    ),
  )
  on_click(Toggle(form.editor), toggle)
  on_click(form.apply, apply)
  on_click(form.confirm, confirm)
}

///|
fn display_trial(form : @ui.TrialEditor, view : @ui.TrialView) -> Unit {
  show_review(
    form.editor,
    match view {
      Pending(remaining~) | Unverified(remaining~) => Some(remaining)
      _ => None
    },
  )
  match view {
    Pending(..) | Unverified(..) => {
      set_editor(form.editor, true)
      localized(form.result, () => {
        if view.allows(Confirm) {
          tr(Deadline)
        } else {
          tr(TrialUnverified)
        }
      })
    }
    Queued(Confirm) => set_label(form.result, Saving)
    Queued(Apply) | Waiting | Editable => ()
  }
  disabled(Toggle(form.editor), view is (Pending(..) | Unverified(..)))
  disabled(form.apply, !view.allows(Apply))
  disabled(form.confirm, !view.allows(Confirm))
}

///|
fn show_review(editor : @ui.Editor, seconds : UInt64?) -> Unit {
  if seconds is Some(remaining) {
    set_label(Remaining(editor), DeadlineShort(seconds=remaining.to_string()))
    attr(Review(editor), "data-state", "pending")
  } else {
    attr(Review(editor), "data-state", "idle")
  }
}

///|
fn reveal_editor(toggle : String) -> Unit {
  let node = @browser.by_id(toggle)
  let panel = @browser.by_id(node.attr("aria-controls"))
  if panel.top() + panel.height() > @browser.viewport_height() {
    node.scroll_start()
  }
}

///|
fn toggle_editor(editor : @ui.Editor) -> Unit {
  let open = !expanded.contains(editor)
  set_editor(editor, open)
  // Only a local gesture should move the viewport. Another tab can
  // open a trial for review while the operator is editing elsewhere.
  if open {
    reveal_editor(@ui.Element::Toggle(editor).id())
  }
}
