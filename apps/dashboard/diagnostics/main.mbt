///|
/// Both read-only and writable firmware use this small subscriber. The
/// installation client is loaded separately, only when the device permits it.
fn english() -> Bool {
  @browser.language() == "en"
}

///|
fn writable() -> Bool {
  @browser.by_id(@ui.FirmwareElement::InstallTemplate.id()).exists() ||
  @browser.by_id(@ui.FirmwareElement::Install.id()).exists()
}

///|
fn media(
  code : String,
  title : String,
  note : String,
  check : Bool,
  install : Bool,
) -> Unit {
  let h = @browser.select("h1")
  h.set_attr("data-state", code)
  h.set_text(title)
  @browser.by_id("media-note").set_text(note)
  if !check {
    let n = @browser.by_id("check")
    if n.exists() {
      n.closest("form").remove()
    }
  }
  if install {
    let t = @browser.by_id("install-template")
    if t.exists() {
      t.activate()
    }
  }
}

///|
fn dom_stage(code : String, text : String, percent : Int32) -> Unit {
  let node = @browser.by_id("activity")
  node.set_attr("data-state", code)
  node.set_text(text)
  @browser.by_id("write-progress").progress(percent)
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
  let check = @browser.by_id(@ui.FirmwareElement::Check.id())
  if check.exists() {
    check.toggle_attr("disabled", locked.val || checking.val)
  }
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
        if @browser.by_id(@ui.FirmwareElement::Install.id()).exists() &&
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
  if @browser.by_id(@ui.FirmwareElement::Check.id()).exists() {
    bindings.keep(
      @browser.by_id(@ui.FirmwareElement::Check.id())
      .closest("form")
      .listen("submit", event => {
        event.prevent()
        guard !locked.val && !checking.val else { return }
        checking.val = true
        controls()
        requests.keep(
          @transport.request(
            "POST",
            @browser.by_id(@ui.FirmwareElement::Check.id()).action(),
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

///|
fn open_router() -> Unit {
  let link = @browser.select("#activity + a")
  link.remove_attr("hidden")
  let target = link.href()
  let activity = @browser.by_id("activity")
  activity.set_text(
    if english() {
      "Restarting. Stay connected by cable. The dashboard will open when the router is ready."
    } else {
      "正在重启，请保持网线连接。路由器就绪后将自动打开管理页面。"
    },
  )
  let deadline = @browser.monotonic() + 120000.0
  fn check() {
    if @browser.monotonic() >= deadline {
      activity.set_text(
        if english() {
          "Router not reached. Reconnect the cable to renew your lease, then open the dashboard below. If Rescue returns, check the installation status. Check certificate warnings against the kit."
        } else {
          "暂时无法连接路由器。请重新插拔网线以更新租约，再打开下方管理页面。若回到救援模式，请查看安装状态。若出现证书警告，请核对验收包中的证书。"
        },
      )
    } else {
      requests.keep(
        @browser.probe_image(@browser.resolve_url("/mark.webp", target), 5000, ok => {
          if ok {
            @browser.replace_location(target)
          } else {
            requests.keep(@browser.timer(2000, check))
          }
        }),
      )
    }
  }
  requests.keep(@browser.timer(5000, check))
}
