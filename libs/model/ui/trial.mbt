///|
/// One contract for the static page and the live controls. System updates
/// have their own lifecycle and cannot be constructed as a network trial.
pub struct TrialEditor {
  kind : @model.NetworkKind
  editor : Editor
  apply : Element
  confirm : Element
  result : Element
  apply_label : Message
  toggle_label : Message
}

///|
pub let wired_trial : TrialEditor = {
  kind: Wired,
  editor: Wired,
  apply: Apply,
  confirm: Confirm,
  result: Result,
  apply_label: Apply,
  toggle_label: WiredSettings,
}

///|
pub let wireless_trial : TrialEditor = {
  kind: Wireless,
  editor: Wireless,
  apply: WifiApply,
  confirm: WifiConfirm,
  result: WifiResult,
  apply_label: WifiApply,
  toggle_label: WifiSettings,
}

///|
pub fn TrialEditor::action(
  self : TrialEditor,
  action : @model.TrialAction,
) -> @model.AdminAction {
  Configure(self.kind, action)
}

///|
/// The owner confirms or restores. Reaching zero in the browser cannot
/// re-enable editing before the next authoritative observation.
#derive(Eq, Debug)
pub(all) enum TrialView {
  Waiting
  Queued(@model.TrialAction)
  Editable
  Pending(remaining~ : UInt64)
  Unverified(remaining~ : UInt64)
}

///|
pub fn trial_view(deadline : Int32?, uptime : UInt64) -> TrialView {
  match deadline {
    Some(0) => Editable
    Some(end) if end > 0 => {
      let until = end.to_uint64()
      Pending(remaining=until - uptime.min(until))
    }
    _ => Waiting
  }
}

///|
pub fn TrialView::allows(self : TrialView, action : @model.TrialAction) -> Bool {
  match self {
    Waiting | Queued(_) | Unverified(..) => false
    Editable => action is Apply
    Pending(remaining~) => remaining > 0UL && action is Confirm
  }
}
