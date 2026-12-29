///|
fn bind(hide : () -> Unit, restore : () -> Unit) -> Unit {
  ignore(
    @browser.page(
      persisted => {
        hide()
        for _, r in timers {
          r.release()
        }
        timers.clear()
        if !persisted {
          listeners.clear()
        }
      },
      restore,
    ),
  )
}

///|
fn observe(
  path : String,
  id : Int32,
  body : String,
  chunk : (Int32, String) -> Unit,
  done : (Int32, Int32, String) -> Unit,
) -> Unit {
  feed_scope.clear()
  let req = @browser.request("POST", path)
  req.header("Accept", "text/event-stream")
  req.header("Content-Type", "application/json")
  feed_scope.keep(
    req.stream(
      body,
      0,
      res => {
        guard res.status() == 200 &&
          res.header("Content-Type") == "text/event-stream" else {
          return false
        }
        // A loopback server may be replaced between two successful batches.
        let revision = res.header("X-OpenLepus-UI")
        if !revision.is_empty() {
          check_on_resume.val = false
          let meta = @browser.select("meta[name=ui-revision]")
          if meta.exists() {
            @browser.select(".ui-revision").toggle_attr(
              "hidden",
              meta.attr("content") == revision,
            )
          }
        }
        true
      },
      s => chunk(id, s),
      (res, _) => done(id, res.status(), res.header("X-OpenLepus-Code")),
    ),
  )
}

///|
fn close_observation() -> Unit {
  cancel_timer("batch")
  feed_scope.clear()
}

///|
fn schedule(
  name : String,
  token : Int32,
  ms : Int32,
  cb : (Int32) -> Unit,
) -> Unit {
  cancel_timer(name)
  if ms > 0 {
    timers[name] = @browser.timer(ms, () => {
      timers.remove(name)
      cb(token)
    })
  }
}

///|
let topics : Array[@model.Topic] = []

///|
let active : Ref[@subscription.Client?] = { val: None, }

///|
fn client() -> @subscription.Client {
  active.val.unwrap()
}

///|
let has_reading : Ref[Bool] = { val: false, }

///|
let readings : Readings = Readings()

///|
fn status(state : String, message : () -> String) -> Unit {
  attr(Status, "data-state", state)
  localized(Feedback, message)
}

///|
let effects : Array[@subscription.Effect] = []

///|
/// Rendering a trial can open the editor and request history synchronously.
/// Finish publishing the current reading before revoking it for the new
/// selection. Drain nested effects before returning control to the browser.
fn apply(effect : @subscription.Effect) -> Unit {
  effects.push(effect)
  if effects.length() > 1 {
    return
  }
  defer effects.clear()
  for i = 0; i < effects.length(); i = i + 1 {
    render_effect(effects[i])
  }
}

///|
fn render_effect(effect : @subscription.Effect) -> Unit {
  match effect {
    Observe(id, body) =>
      observe(
        @model.EVENTS_PATH,
        id,
        body,
        (id, text) => client().chunk(id, text),
        (id, status, code) => {
          client().ended(id, status == 400 && code == "invalid_selection")
        },
      )
    NextBatch(id) => schedule("batch", id, 700, id => client().next_batch(id))
    Close => {
      attr(Status, "data-progress", "false")
      close_observation()
    }
    SetTimer(token, ms) =>
      schedule("subscription", token, ms, t => client().timeout(t))
    History(window) => receive_activity(window)
    Progress(stage) =>
      if has(Maintenance) {
        display_maintenance(stage, fallback=true)
      }
    Reselecting => publish(None, interrupted=false)
    Changed(sample) => publish(sample, interrupted=sample is None)
  }
}

///|
/// Revoke write access while waiting for a replacement snapshot. A new
/// selection alone does not establish a gap in the device samples.
fn publish(sample : @model.Values?, interrupted~ : Bool) -> Unit {
  readings.publish(sample)
  if has(ServiceRestartRefresh) {
    service_availability(sample)
  }
  if sample is Some(values) {
    if check_on_resume.val {
      check_on_resume.val = false
      check_dashboard_revision()
    }
    let updated = clock_ms()
    localized(Updated, () => tr(Updated(time=local_time(updated))))
    has_reading.val = true
    // A standalone editor should explain why changes are temporarily
    // disabled even if this composition has no system card.
    let stage = values.maintenance
    let note = () => {
      if stage is Some(stage) && !has(Maintenance) {
        locale.get().maintenance_text(stage)
      } else {
        ""
      }
    }
    status("fresh", note)
  } else {
    render_operations()
    if interrupted {
      check_on_resume.val = has_reading.val
      revision_check.clear()
      chart.history.interrupt()
      traffic.history.interrupted = true
    }
    if has_reading.val {
      if has(Link(Wan)) {
        write_reading(Link(Wan), Status("unknown", LastKnown))
      }
      if has(WifiState) {
        set_label(WifiState, LastKnown)
        attr(WifiState, "data-state", "unknown")
        set_label(WifiClients, StationsUnknown)
      }
      for id in [@ui.Element::GatewayWhen, WifiWhen, LeaseWhen] {
        if has(id) {
          attr(id, "data-state", "unknown")
          set_label(id, LastKnown)
        }
      }
      if has(TrafficWhen) && traffic.held is None {
        set_label(TrafficWhen, LastKnown)
      }
      status("stale", () => tr(Stale))
    } else {
      status("unavailable", () => tr(Retry))
    }
  }
}

///|
fn language() -> String {
  @browser.language()
}

///|
let locale : @signals.Signal[@ui.Locale] = @signals.signal(ZhCN)

///|
fn tr(key : @ui.Message) -> String {
  locale.get().text(key)
}

///|
fn main {
  bind_language(() => change_language())
  locale.set(@ui.negotiate(language()))
  // Bind once for the lifetime of the page, independently of reconnections.
  let cards = @ui.card_library().filter(card => has(card.anchor()))
  for card in cards {
    mount(card)
  }
  if has(Controller) {
    ignore(
      readings.network(net => net.controller, state => {
        let (kind, message) = match state {
          Some(Current) => ("current", () => "")
          Some(Stale) => ("stale", () => tr(ControllerStale))
          None => ("unknown", () => tr(ControllerUnknown))
        }
        attr(Controller, "data-state", kind)
        localized(Controller, message)
      }),
    )
  }
  if has(Storage) {
    ignore(
      readings.network(
        net => if net.controller == Some(Current) { net.storage } else { None },
        status => {
          guard status is Some(storage) else {
            text(Storage, "")
            attr(Storage, "data-state", "unknown")
            attr(Storage, "data-wired", "unknown")
            attr(Storage, "data-wireless", "unknown")
            return
          }
          attr(Storage, "data-wired", storage.wired.code())
          attr(Storage, "data-wireless", storage.wireless.code())
          attr(
            Storage,
            "data-state",
            if !storage.allows(None) {
              "fault"
            } else if storage.wired == Restored || storage.wireless == Restored {
              "restored"
            } else {
              "ready"
            },
          )
          localized(Storage, () => {
            let messages = [
              tr(Storage(Wired, storage.wired)),
              tr(Storage(Wireless, storage.wireless)),
            ]
            messages.filter(s => !s.is_empty()).join(" ")
          })
        },
      ),
    )
  }
  topics.append(@ui.page_topics(cards))
  active.val = Some(@subscription.Client::new(apply))
  if has(Resources) {
    attr(Resources, "open", "")
    requests.keep(
      @transport.request("GET", "/api/v1/hardware", "", 5000, 1024, (
        status,
        body,
        _,
        _,
      ) => {
        if status == 200 && body.split("\n").collect() is [hardware, kernel] {
          text(HardwareInfo, hardware.to_owned())
          text(KernelInfo, kernel.to_owned())
        }
      }),
    )
    listeners.on_toggle(@ui.Element::Resources.id(), open => {
      if open && !topics.contains(Memory) {
        topics.push(Memory)
        client().subscribe([Memory])
      } else if !open && topics.contains(Memory) {
        topics.retain(t => t != Memory)
        chart.history.interrupt()
        client().unsubscribe([Memory])
      }
    })
  }
  bind_activity()
  bind_controls()
  if has(ServiceRestartRefresh) {
    bind_service_restart()
  }
  bind(
    () => {
      client().unsubscribe(topics)
      requests.clear()
      revision_check.clear()
      service_work.clear()
      service_ticket.val += 1
      if has(ServiceRestartRefresh) {
        service_availability(None)
        set_restart_phase(Idle)
      }
      @transfer.suspend()
    },
    () => {
      @transfer.restore()
      apply(Changed(None))
      client().subscribe(topics)
    },
  )
  status("loading", () => tr(Reading))
  client().subscribe(topics)
}

///|
let check_on_resume : Ref[Bool] = Ref(false)

///|
let revision_check : @browser.Scope = @browser.Scope::new()

///|
/// Check once after a gap. A forced reload would discard a draft or
/// interrupt a confirmation. Never resubmit an operation on reconnect.
fn check_dashboard_revision() -> Unit {
  let meta = @browser.select("meta[name=ui-revision]")
  guard meta.exists() else { return }
  let revision = meta.attr("content")
  revision_check.clear()
  revision_check.keep(
    @browser.request("GET", "/").send("", 5000, 131072, (res, html, ok) => {
      if ok &&
        res.status() == 200 &&
        res.header("Content-Type").has_prefix("text/html") {
        @browser.select(".ui-revision").toggle_attr(
          "hidden",
          html.contains("content=\"\{revision}\""),
        )
      }
    }),
  )
}
