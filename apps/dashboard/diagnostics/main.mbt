///|
/// Both read-only and writable firmware use this small subscriber. The
/// installation client is loaded separately, only when the device permits it.
fn english() -> Bool {
  @browser.language() == "en"
}

///|
fn writable() -> Bool {
  @browser.exists(@ui.FirmwareElement::InstallTemplate.id()) ||
  @browser.exists(@ui.FirmwareElement::Install.id())
}

///|
fn media(
  code : String,
  title : String,
  note : String,
  check : Bool,
  install : Bool,
) -> Unit {
  @browser.status("h1", code, title)
  @browser.set_text("media-note", note)
  if !check {
    @browser.remove_form("check")
  }
  if install {
    @browser.activate("install-template")
  }
}

///|
fn display_stage(code : String, text : String, percent : Int32) -> Unit {
  @browser.status("#activity", code, text)
  @browser.progress("write-progress", percent)
  if code == "restarting" && @browser.origin() == "https://rescue.local" {
    open_router()
  }
}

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
  @browser.set_disabled(
    @ui.FirmwareElement::Check.id(),
    locked.val || checking.val,
  )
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
  display_stage(code, text, percent)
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
        if @browser.exists(@ui.FirmwareElement::Install.id()) &&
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
  bindings.on_submit(@ui.FirmwareElement::Check.id(), action => {
    guard !locked.val && !checking.val else { return }
    checking.val = true
    controls()
    requests.keep(
      @transport.request("POST", action, "", 5000, 4096, (status, _, _, _) => {
        checking.val = false
        if status < 200 || status >= 300 {
          reconnect()
        }
        controls()
      }),
    )
  })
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

///|
fn open_router() -> Unit {
  let target = @browser.reveal_link("#activity + a")
  @browser.set_text(
    "activity",
    if english() {
      "Restarting. Stay connected by cable. The dashboard will open when the router is ready."
    } else {
      "正在重启，请保持网线连接。路由器就绪后将自动打开管理页面。"
    },
  )
  let handoff = @browser.Scope::new()
  requests.on_clear(() => handoff.clear())
  let mut delay = 1000
  fn connect_router() {
    handoff.clear()
    fn retry() {
      handoff.clear()
      handoff.keep(@browser.timer(delay, connect_router))
      delay = (delay * 2).min(8000)
    }
    handoff.keep(
      @browser.events(
        @browser.resolve_url(@rescue.READY_PATH, target),
        data => {
          if data == "ready" {
            requests.clear()
            @browser.replace_location(target)
          }
        },
        retry,
      ),
    )
    handoff.keep(@browser.timer(10000, retry))
  }
  requests.keep(
    @browser.timer(120000, () => {
      handoff.clear()
      @browser.set_text(
        "activity",
        if english() {
          "Router not reached. Reconnect the cable to renew your lease, then open the dashboard below. If Rescue returns, check the installation status. Check certificate warnings against the kit."
        } else {
          "暂时无法连接路由器。请重新插拔网线以更新租约，再打开下方管理页面。若回到救援模式，请查看安装状态。若出现证书警告，请核对验收包中的证书。"
        },
      )
    }),
  )
  requests.keep(@browser.timer(5000, connect_router))
}
