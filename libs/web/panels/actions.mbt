///|
pub fn probe(
  action : @ui.ProbeAction,
) -> @components.Action[@ui.Message, @ui.ProbeAction] {
  @components.action(Probe(action), on_click=action, key=@ui.Message::code)
}

///|
pub let show_restart : @components.ButtonProps[@ui.Element, @ui.Message] = {
  id: ShowRestart,
  label: RestartAction,
}

///|
pub let restart : @components.ConfirmationProps[@ui.Element, @ui.Message] = {
  id: RestartForm,
  prompt: Message(RestartInfo),
  confirm: { id: DoRestart, label: ConfirmRestart, },
  cancel: { id: CancelRestart, label: Cancel, },
}

///|
pub let show_reset : @components.ButtonProps[@ui.Element, @ui.Message] = {
  id: ShowReset,
  label: Reset,
}

///|
pub let reset_text : @ui.Element = ResetText

///|
pub let reset : @components.ConfirmationProps[@ui.Element, @ui.Message] = {
  id: ResetForm,
  prompt: TextEntry(reset_text, ResetInfo),
  confirm: { id: DoReset, label: Erase, },
  cancel: { id: CancelReset, label: Cancel, },
}

///|
pub let service_label : @ui.Element = ServiceRestartLabel

///|
pub let service_restart : @components.ConfirmationProps[
  @ui.Element,
  @ui.Message,
] = {
  id: ServiceRestartReview,
  prompt: Live(service_label),
  confirm: { id: ServiceRestartConfirm, label: ConfirmRestart, },
  cancel: { id: ServiceRestartCancel, label: Cancel, },
}
