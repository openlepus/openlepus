///|
/// Both read-only and writable firmware use this small subscriber. The
/// installation client is loaded separately, only when the device permits it.
fn bind(
  check : String,
  template : String,
  install : String,
  activity : String,
  note : String,
  progress : String,
) -> Unit = "diagnostics" "bind"

///|
fn subscribe(path : String, receive : FuncRef[(String) -> Unit]) -> Unit = "diagnostics" "subscribe"

///|
fn english() -> Bool = "diagnostics" "english"

///|
fn writable() -> Bool = "diagnostics" "writable"

///|
fn media(
  code : String,
  title : String,
  note : String,
  check : Bool,
  install : Bool,
) -> Unit = "diagnostics" "media"

///|
fn stage(
  code : String,
  text : String,
  busy : Bool,
  terminal : Bool,
  percent : Int32,
) -> Unit = "diagnostics" "stage"

///|
let previous : Ref[@rescue.Observation?] = Ref(None)

///|
fn render(data : String) -> Unit {
  let lang : @ui.Locale = if english() { En } else { ZhCN }
  let last = previous.val
  let next = @rescue.Observation::parse(data)
  previous.val = next
  guard next is Some(state) else {
    stage("stale", lang.stage_text(None), true, false, -1)
    return
  }
  if last.map(s => s.media) != Some(state.media) {
    let disk = state.media
    media(
      disk.code(),
      lang.media_text(disk),
      lang.media_note(disk, writable=writable()),
      disk == Unverified,
      disk.action() == Some(Install) && writable(),
    )
  }
  if last.map(s => s.stage) != Some(state.stage) {
    stage(
      state.stage.code(),
      lang.stage_text(Some(state.stage)),
      state.stage.busy(),
      state.stage == Restarting,
      if state.stage is Writing(percent~) {
        percent
      } else {
        -1
      },
    )
  }
}

///|
fn main {
  bind(
    @ui.FirmwareElement::Check.id(),
    @ui.FirmwareElement::InstallTemplate.id(),
    @ui.FirmwareElement::Install.id(),
    @ui.FirmwareElement::Activity.id(),
    @ui.FirmwareElement::MediaNote.id(),
    @ui.FirmwareElement::WriteProgress.id(),
  )
  subscribe(@ascii.decode_lossy(@rescue.EVENTS_PATH), data => render(data))
}
