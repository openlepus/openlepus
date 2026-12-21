///|
fn bind(hide : FuncRef[() -> Unit], restore : FuncRef[() -> Unit]) -> Unit = "browser" "bind"

///|
fn open_socket(
  path : String,
  id : Int32,
  opened : FuncRef[(Int32) -> Unit],
  received : FuncRef[(Int32, String) -> Unit],
  closed : FuncRef[(Int32, Bool) -> Unit],
) -> Unit = "browser" "open"

///|
fn use_events() -> Bool = "browser" "events"

///|
fn observe(
  path : String,
  id : Int32,
  body : String,
  chunk : FuncRef[(Int32, String) -> Unit],
  done : FuncRef[(Int32, Bool) -> Unit],
) -> Unit = "browser" "observe"

///|
fn close_socket() -> Unit = "browser" "close"

///|
fn send(message : String) -> Unit = "browser" "send"

///|
fn schedule(
  name : String,
  token : Int32,
  ms : Int32,
  cb : FuncRef[(Int32) -> Unit],
) -> Unit = "browser" "schedule"

///|
let topics : Array[@model.Topic] = []

///|
// Wasm FuncRef callbacks cannot capture locals. Initialize this page's
// client before registering any browser events.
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
fn status(state : String, message : String) -> Unit {
  attr(Status, "data-state", state)
  text(Feedback, message)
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
        (id, invalid) => client().ended(id, invalid),
      )
    NextBatch(id) => schedule("batch", id, 700, id => client().next_batch(id))
    Open(id) =>
      open_socket(
        @model.WS_PATH,
        id,
        id => client().opened(id),
        (id, text) => client().message(id, text),
        (id, invalid_command) => client().disconnected(id, invalid_command~),
      )
    Close => {
      attr(Status, "data-progress", "false")
      close_socket()
    }
    Send(message) => send(message)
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
  if sample is Some(values) {
    text(Updated, tr(Updated(time=local_time(clock_ms()))))
    has_reading.val = true
    // A standalone editor should explain why changes are temporarily
    // disabled even if this composition has no system card.
    let note = if values.maintenance is Some(stage) && !has(Maintenance) {
      locale.val.maintenance_text(stage)
    } else {
      ""
    }
    status("fresh", note)
  } else {
    render_operations()
    if interrupted {
      chart.history.interrupt()
      traffic.history.interrupted = true
    }
    if has_reading.val {
      if has(Link(Wan)) {
        text(Link(Wan), tr(LastKnown))
        attr(Link(Wan), "data-state", "unknown")
      }
      if has(WifiState) {
        text(WifiState, tr(LastKnown))
        attr(WifiState, "data-state", "unknown")
        text(WifiClients, tr(StationsUnknown))
      }
      if has(DhcpStatus) {
        unknown_dhcp()
      }
      for id in [@ui.Element::GatewayWhen, WifiWhen, LeaseWhen] {
        if has(id) {
          attr(id, "data-state", "unknown")
          text(id, tr(LastKnown))
        }
      }
      if has(TrafficWhen) && traffic.held is None {
        text(TrafficWhen, tr(LastKnown))
      }
      status("stale", tr(Stale))
    } else {
      status("unavailable", tr(Retry))
    }
  }
}

///|
fn language() -> String = "browser" "language"

///|
let locale : Ref[@ui.Locale] = { val: ZhCN, }

///|
fn tr(key : @ui.Message) -> String {
  locale.val.text(key)
}

///|
fn main {
  locale.val = @ui.negotiate(language())
  // Bind once for the lifetime of the page, independently of reconnections.
  let cards = @ui.card_library().filter(card => has(card.anchor()))
  for card in cards {
    mount(card)
  }
  if has(Controller) {
    ignore(
      readings.network(net => net.controller, state => {
        let (kind, message) = match state {
          Some(Current) => ("current", "")
          Some(Stale) => ("stale", tr(ControllerStale))
          None => ("unknown", tr(ControllerUnknown))
        }
        attr(Controller, "data-state", kind)
        text(Controller, message)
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
          let messages = [
            tr(Storage(Wired, storage.wired)),
            tr(Storage(Wireless, storage.wireless)),
          ]
          text(Storage, messages.filter(s => !s.is_empty()).join(" "))
        },
      ),
    )
  }
  topics.append(@ui.page_topics(cards))
  active.val = Some(@subscription.Client::new(apply, events=use_events()))
  if has(Resources) {
    topics.retain(t => t != Memory)
    on_toggle(@ui.Element::Resources.id(), open => {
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
  bind(() => client().unsubscribe(topics), () => {
    apply(Changed(None))
    client().subscribe(topics)
  })
  status("loading", tr(Reading))
  client().subscribe(topics)
}
