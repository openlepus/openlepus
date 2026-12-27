///|
/// Both read-only and writable firmware use this small subscriber. The
/// installation client is loaded separately, only when the device permits it.
fn english() -> Bool = "diagnostics" "english"

///|
fn writable() -> Bool {
  @browser.has(@ui.FirmwareElement::InstallTemplate.id()) ||
  @browser.has(@ui.FirmwareElement::Install.id())
}

///|
fn media(
  code : String,
  title : String,
  note : String,
  check : Bool,
  install : Bool,
) -> Unit = "diagnostics" "media"

///|
fn dom_stage(code : String, text : String, percent : Int32) -> Unit = "diagnostics" "stage"

///|
let bindings : @browser.Scope = @browser.Scope::new()

///|
let observation : @browser.Scope = @browser.Scope::new()

///|
let watchdog : @browser.Scope = @browser.Scope::new()

///|
let loader : @browser.Scope = @browser.Scope::new()

///|
let requests : @browser.Scope = @browser.Scope::new()

///|
let locked : Ref[Bool] = Ref(true)

///|
let checking : Ref[Bool] = Ref(false)

///|
let loaded : Ref[Bool] = Ref(false)

///|
let loading : Ref[Bool] = Ref(false)

///|
fn controls() -> Unit {
  @browser.disabled(@ui.FirmwareElement::Check.id(), locked.val || checking.val)
  @transport.set_availability(!locked.val)
}

///|
fn stop() -> Unit {
  observation.clear()
  watchdog.clear()
}

///|
fn stage(
  code : String,
  text : String,
  busy : Bool,
  terminal : Bool,
  percent : Int32,
) -> Unit {
  dom_stage(code, text, percent)
  locked.val = busy
  controls()
  if terminal {
    stop()
  }
}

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
    if disk != Unverified {
      bindings.clear()
    }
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
fn reconnect() -> Unit {
  stop()
  render("")
  watchdog.keep(@browser.timer(1000, connect))
}

///|
fn arm(ms : Int32) -> Unit {
  watchdog.clear()
  watchdog.keep(@browser.timer(ms, reconnect))
}

///|
fn connect() -> Unit {
  stop()
  arm(3000)
  observation.keep(
    @browser.events(
      @ascii.decode_lossy(@rescue.EVENTS_PATH),
      data => {
        arm(15000)
        render(data)
        if @browser.has(@ui.FirmwareElement::Install.id()) &&
          !loaded.val &&
          !loading.val {
          loading.val = true
          loader.keep(
            @transport.load_recovery(10000, ok => {
              loading.val = false
              loaded.val = ok
              controls()
            }),
          )
        }
      },
      reconnect,
    ),
  )
}

///|
fn mount() -> Unit {
  bindings.clear()
  previous.val = None
  render("")
  if @browser.has(@ui.FirmwareElement::Check.id()) {
    bindings.keep(
      @browser.on_form(@ui.FirmwareElement::Check.id(), () => {
        guard !locked.val && !checking.val else { return }
        checking.val = true
        controls()
        requests.keep(
          @transport.request(
            "POST",
            @browser.action(@ui.FirmwareElement::Check.id()),
            "",
            5000,
            4096,
            (status, _, _, _) => {
              checking.val = false
              if status < 200 || status >= 300 {
                reconnect()
              }
              controls()
            },
          ),
        )
      }),
    )
  }
  connect()
}

///|
fn main {
  mount()
  ignore(
    @browser.page(
      _ => {
        stop()
        bindings.clear()
        loader.clear()
        requests.clear()
        loading.val = false
        checking.val = false
      },
      mount,
    ),
  )
}
