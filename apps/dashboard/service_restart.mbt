///|
fn service_snapshot_request(
  ticket : Int32,
  manager_path : String,
  network_path : String,
  done : (Int32, String, String, String) -> Unit,
) -> Unit {
  let bodies = ["", "", ""]
  let remaining = Ref(3)
  for
    index, path in [
      @model.AdminAction::ServiceRestart.path(),
      manager_path,
      network_path,
    ] {
    requests.keep(
      @transport.request("GET", path, "", 5000, 512, (status, body, _, _) => {
        bodies[index] = if status >= 200 && status < 300 { body } else { "" }
        remaining.val -= 1
        if remaining.val == 0 {
          done(ticket, bodies[0], bodies[1], bodies[2])
        }
      }),
    )
  }
}

///|
fn service_submit(
  path : String,
  result_path : String,
  body : String,
  done : (Bool, String) -> Unit,
  ticket : Int32,
  linked : (Int32, String) -> Bool,
) -> Unit {
  let before = service_epoch.val
  service_work.clear()
  service_work.keep(
    @transport.request(
      "POST",
      path,
      body,
      if result_path.is_empty() {
        15000
      } else {
        3000
      },
      1048576,
      (status, message, code, operation) => {
        guard linked(ticket, operation) else { return }
        let ok = status >= 200 && status < 300 && !code.is_empty()
        let message = if code.is_empty() { "" } else { message }
        if result_path.is_empty() ||
          ok ||
          (!message.is_empty() && code != "service_restart_unknown") {
          done(ok, message)
        } else {
          // Wait for a new SSE reading before asking the replacement owner
          // for the original receipt. Never replay the control request.
          let deadline = @browser.monotonic() + 13000.0
          service_work.keep(
            @browser.timer(13000, () => {
              if linked(ticket, "") {
                receipt.val = None
                service_work.clear()
                done(false, "")
              }
            }),
          )
          fn read() {
            guard linked(ticket, "") else { return }
            let remaining = (deadline - @browser.monotonic()).to_int()
            guard remaining > 0 else { return }
            service_work.keep(
              @transport.request(
                "POST",
                result_path,
                body,
                remaining,
                1048576,
                (status, reply, code, _) => {
                  guard linked(ticket, "") else { return }
                  service_work.clear()
                  done(
                    status >= 200 && status < 300 && !code.is_empty(),
                    if code.is_empty() {
                      ""
                    } else {
                      reply
                    },
                  )
                },
              ),
            )
          }
          if service_epoch.val != before && restart_view.val.ready {
            read()
          } else {
            receipt.val = Some(read)
          }
        }
      },
    ),
  )
}

///|
let service_work : @browser.Scope = @browser.Scope::new()

///|
let service_epoch : Ref[Int32] = Ref(0)

///|
let receipt : Ref[(() -> Unit)?] = Ref(None)

///|
priv struct RestartOptions {
  snapshot : @service.RestartSnapshot?
  manager : @service.SupervisorRestartIntent?
  network : @service.SupervisorRestartIntent?
}

///|
priv enum RestartPhase {
  Idle
  Loading
  Loaded(RestartOptions)
  Submitting
}

///|
priv struct RestartView {
  ready : Bool
  phase : RestartPhase
}

///|
fn RestartView::can_refresh(self : RestartView) -> Bool {
  self.ready && self.phase is (Idle | Loaded(_))
}

///|
let restart_view : Ref[RestartView] = Ref({ ready: false, phase: Idle, })

///|
let restart_buttons : Array[@components.Field[@ui.Element, RestartView, Bool]] = restart_controls()

///|
let render_restart : (RestartView?) -> Unit = @components.bindings(
  restart_buttons,
  (id, enabled) => disabled(id, !enabled),
)

///|
fn publish_restart(view : RestartView) -> Unit {
  restart_view.val = view
  render_restart(Some(view))
}

///|
fn set_restart_phase(phase : RestartPhase) -> Unit {
  publish_restart({ ..restart_view.val, phase, })
}

///|
fn restart_controls() -> Array[
  @components.Field[@ui.Element, RestartView, Bool],
] {
  [
    @components.field(ServiceRestartRefresh, state => state.can_refresh()),
    @components.field(ServiceRestartManager, state => {
      state.ready && state.phase is Loaded({ manager: Some(_), .. })
    }),
    @components.field(ServiceRestartNetwork, state => {
      state.ready && state.phase is Loaded({ network: Some(_), .. })
    }),
    @components.field(ServiceRestartHttps, state => {
      state.ready &&
      state.phase is Loaded({ snapshot: Some({ https: Some(_), .. }), .. })
    }),
    @components.field(ServiceRestartNtp, state => {
      state.ready &&
      state.phase is Loaded({ snapshot: Some({ ntp: Some(_), .. }), .. })
    }),
    @components.field(ServiceRestartDns, state => {
      state.ready &&
      state.phase is Loaded({ snapshot: Some({ lan_dns: Some(_), .. }), .. })
    }),
    @components.field(ServiceRestartDhcp, state => {
      state.ready &&
      state.phase is Loaded({ snapshot: Some({ lan_dhcp: Some(_), .. }), .. })
    }),
  ]
}

///|
priv enum ServiceReview {
  NetworkWorker(@service.RestartIntent)
  Supervised(@service.SupervisorRestartIntent)
}

///|
let service_review : Ref[ServiceReview?] = Ref(None)

///|
let service_ticket : Ref[Int32] = Ref(0)

///|
fn close_service_review() -> Unit {
  service_review.val = None
  attr(@panels.service_restart.id, "data-state", "closed")
  disabled(@panels.service_restart.confirm.id, true)
}

///|
fn choose_service(target : @service.RestartTarget) -> Unit {
  guard restart_view.val.phase is Loaded({ snapshot: Some(snapshot), .. }) else {
    return
  }
  let (epoch, label) : (UInt64?, @ui.Message) = match target {
    LanDns => (snapshot.lan_dns, ServiceRestartReviewDns)
    LanDhcp => (snapshot.lan_dhcp, ServiceRestartReviewDhcp)
    Https => (snapshot.https, ServiceRestartReviewHttps)
    Ntp => (snapshot.ntp, ServiceRestartReviewNtp)
    _ => return
  }
  guard epoch is Some(epoch) else { return }
  let operation = if target is Https { Some(service_operation()) } else { None }
  open_service_review(
    NetworkWorker({ owner: snapshot.owner, target, epoch, operation, }),
    label,
  )
}

///|
fn service_operation() -> String {
  @browser.uuid()
}

///|
fn open_service_review(review : ServiceReview, label : @ui.Message) -> Unit {
  service_review.val = Some(review)
  set_label(@panels.service_label, label)
  attr(@panels.service_restart.id, "data-state", "open")
  disabled(@panels.service_restart.confirm.id, false)
  focus(@panels.service_restart.cancel.id)
}

///|
/// A lost feed invalidates a review, including a snapshot still in flight.
/// Keep any submitted request separate so reconnect never resubmits it.
fn service_availability(sample : @model.Values?) -> Unit {
  if sample is Some(_) {
    service_epoch.val += 1
  }
  if sample is Some(_) && receipt.val is Some(read) {
    receipt.val = None
    read()
  }
  let ready = sample is Some({ network: Some(net), maintenance, .. }) &&
    net.controller == Some(Current) &&
    net.deadline == 0 &&
    net.wired_request is None &&
    !net.trial &&
    maintenance is (None | Some(Idle))
  let view = restart_view.val
  if view.ready == ready {
    return
  }
  if !ready && view.phase is (Loading | Loaded(_)) {
    service_ticket.val += 1
    publish_restart({ ready, phase: Idle, })
    close_service_review()
    set_label(ServiceRestartFeedback, ServiceRestartUnavailable)
  } else {
    publish_restart({ ..view, ready, })
  }
}

///|
fn bind_service_restart() -> Unit {
  render_restart(Some(restart_view.val))
  on_click(ServiceRestartRefresh, () => {
    guard restart_view.val.can_refresh() else { return }
    set_restart_phase(Loading)
    service_ticket.val += 1
    close_service_review()
    set_label(ServiceRestartFeedback, ServiceRestartLoading)
    service_snapshot_request(
      service_ticket.val,
      @model.AdminAction::ManagerRestart.path(),
      @model.AdminAction::NetworkRestart.path(),
      (ticket, body, manager, network) => {
        guard ticket == service_ticket.val else { return }
        let snapshot = Some(@service.RestartSnapshot::decode(body)) catch {
          _ => None
        }
        let intent = Some(@service.SupervisorRestartIntent::decode(manager)) catch {
          _ => None
        }
        let manager = if intent is Some({ target: Manager, .. }) {
          intent
        } else {
          None
        }
        let network = try {
          let reviewed = @service.SupervisorRestartIntent::decode(network)
          if reviewed.target is Network {
            Some(reviewed)
          } else {
            None
          }
        } catch {
          _ => None
        }
        let choices : RestartOptions = { snapshot, manager, network, }
        set_restart_phase(Loaded(choices))
        let view = restart_view.val
        let unavailable = !restart_buttons.any(field => {
          field.id != ServiceRestartRefresh && (field.select)(view)
        })
        localized(ServiceRestartFeedback, () => {
          if unavailable {
            tr(ServiceRestartUnavailable)
          } else {
            ""
          }
        })
      },
    )
  })
  on_click(ServiceRestartNetwork, () => {
    if restart_view.val.phase is Loaded({ network: Some(intent), .. }) {
      open_service_review(Supervised(intent), ServiceRestartReviewNetwork)
    }
  })
  on_click(ServiceRestartManager, () => {
    if restart_view.val.phase is Loaded({ manager: Some(intent), .. }) {
      open_service_review(Supervised(intent), ServiceRestartReviewManager)
    }
  })
  on_click(ServiceRestartHttps, () => choose_service(Https))
  on_click(ServiceRestartNtp, () => choose_service(Ntp))
  on_click(ServiceRestartDns, () => choose_service(LanDns))
  on_click(ServiceRestartDhcp, () => choose_service(LanDhcp))
  on_click(@panels.service_restart.cancel.id, () => close_service_review())
  on_click(@panels.service_restart.confirm.id, () => {
    guard service_review.val is Some(intent) else { return }
    let (path, result_path, body) = try {
      match intent {
        NetworkWorker(request) =>
          (
            @model.AdminAction::ServiceRestart.path(),
            if request.target is Https {
              @model.AdminAction::ServiceResult.path()
            } else {
              ""
            },
            request.encode(),
          )
        Supervised(request) if request.target is Network =>
          (
            @model.AdminAction::NetworkRestart.path(),
            @model.AdminAction::NetworkResult.path(),
            request.encode(),
          )
        Supervised(request) =>
          (
            @model.AdminAction::ManagerRestart.path(),
            @model.AdminAction::ManagerResult.path(),
            request.encode(),
          )
      }
    } catch {
      _ => return
    }
    close_service_review()
    set_restart_phase(Submitting)
    set_label(ServiceRestartFeedback, ServiceRestartSubmitting)
    service_ticket.val += 1
    service_submit(
      path,
      result_path,
      body,
      (ok, message) => {
        set_restart_phase(Idle)
        localized(ServiceRestartFeedback, () => {
          if message.is_empty() {
            tr(ServiceRestartUnknown)
          } else {
            message
          }
        })
        let _ = ok
      },
      service_ticket.val,
      (ticket, _) => ticket == service_ticket.val,
    )
  })
}
