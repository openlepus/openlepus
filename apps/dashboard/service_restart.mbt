///|
fn service_snapshot_request(
  ticket : Int32,
  manager_path : String,
  network_path : String,
  done : FuncRef[(Int32, String, String, String) -> Unit],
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
  done : FuncRef[(Bool, String) -> Unit],
  ticket : Int32,
  linked : FuncRef[(Int32, String) -> Bool],
) -> Unit {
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
          service_poll(
            result_path,
            body,
            ticket,
            @browser.monotonic() + 13000.0,
            done,
            linked,
          )
        }
      },
    ),
  )
}

///|
let service_work : @browser.Scope = @browser.Scope::new()

///|
/// Only query the receipt after a lost reply. Never repeat the command.
fn service_poll(
  path : String,
  body : String,
  ticket : Int32,
  deadline : Double,
  done : FuncRef[(Bool, String) -> Unit],
  linked : FuncRef[(Int32, String) -> Bool],
) -> Unit {
  guard linked(ticket, "") else { return }
  if @browser.monotonic() >= deadline {
    done(false, "")
    return
  }
  service_work.keep(
    @browser.timer(400, () => {
      guard linked(ticket, "") else { return }
      service_work.keep(
        @transport.request("POST", path, body, 1500, 1048576, (
          status,
          message,
          code,
          _,
        ) => {
          guard linked(ticket, "") else { return }
          if !code.is_empty() && code != "service_restart_unknown" {
            done(status >= 200 && status < 300, message)
          } else {
            service_poll(path, body, ticket, deadline, done, linked)
          }
        }),
      )
    }),
  )
}

///|
let service_snapshot : Ref[@service.RestartSnapshot?] = Ref(None)

///|
priv enum ServiceReview {
  NetworkWorker(@service.RestartIntent)
  Supervised(@service.SupervisorRestartIntent)
}

///|
let service_review : Ref[ServiceReview?] = Ref(None)

///|
let network_review : Ref[@service.SupervisorRestartIntent?] = Ref(None)

///|
let manager_review : Ref[@service.SupervisorRestartIntent?] = Ref(None)

///|
let service_ticket : Ref[Int32] = Ref(0)

///|
fn close_service_review() -> Unit {
  service_review.val = None
  attr(ServiceRestartReview, "data-state", "closed")
  disabled(ServiceRestartConfirm, true)
}

///|
fn choose_service(target : @service.RestartTarget) -> Unit {
  guard service_snapshot.val is Some(snapshot) else { return }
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
fn service_operation() -> String = "browser" "serviceOperation"

///|
fn open_service_review(review : ServiceReview, label : @ui.Message) -> Unit {
  service_review.val = Some(review)
  set_label(ServiceRestartLabel, label)
  attr(ServiceRestartReview, "data-state", "open")
  disabled(ServiceRestartConfirm, false)
  focus(@ui.Element::ServiceRestartCancel.id())
}

///|
let service_ready : Ref[Bool] = Ref(false)

///|
let service_loading : Ref[Bool] = Ref(false)

///|
let service_submitting : Ref[Bool] = Ref(false)

///|
/// A lost feed invalidates a review, including a snapshot still in flight.
/// Keep any submitted request separate so reconnect never resubmits it.
fn service_availability(sample : @model.Values?) -> Unit {
  let ready = sample is Some({ network: Some(net), maintenance, .. }) &&
    net.controller == Some(Current) &&
    net.deadline == 0 &&
    net.wired_request is None &&
    !net.trial &&
    maintenance is (None | Some(Idle))
  service_ready.val = ready
  if !ready &&
    (
      service_loading.val ||
      service_snapshot.val is Some(_) ||
      network_review.val is Some(_) ||
      manager_review.val is Some(_)
    ) {
    service_ticket.val += 1
    service_loading.val = false
    service_snapshot.val = None
    manager_review.val = None
    network_review.val = None
    disabled(ServiceRestartManager, true)
    disabled(ServiceRestartNetwork, true)
    disabled(ServiceRestartHttps, true)
    disabled(ServiceRestartNtp, true)
    close_service_review()
    disabled(ServiceRestartDns, true)
    disabled(ServiceRestartDhcp, true)
    set_label(ServiceRestartFeedback, ServiceRestartUnavailable)
  }
  disabled(
    ServiceRestartRefresh,
    !ready || service_loading.val || service_submitting.val,
  )
}

///|
fn bind_service_restart() -> Unit {
  disabled(ServiceRestartRefresh, true)
  on_click(ServiceRestartRefresh, () => {
    guard service_ready.val && !service_loading.val && !service_submitting.val else {
      return
    }
    service_loading.val = true
    service_ticket.val += 1
    service_snapshot.val = None
    manager_review.val = None
    network_review.val = None
    disabled(ServiceRestartManager, true)
    disabled(ServiceRestartNetwork, true)
    disabled(ServiceRestartHttps, true)
    disabled(ServiceRestartNtp, true)
    close_service_review()
    disabled(ServiceRestartRefresh, true)
    disabled(ServiceRestartDns, true)
    disabled(ServiceRestartDhcp, true)
    set_label(ServiceRestartFeedback, ServiceRestartLoading)
    service_snapshot_request(
      service_ticket.val,
      @model.AdminAction::ManagerRestart.path(),
      @model.AdminAction::NetworkRestart.path(),
      (ticket, body, manager, network) => {
        guard ticket == service_ticket.val else { return }
        service_loading.val = false
        disabled(ServiceRestartRefresh, false)
        let snapshot = Some(@service.RestartSnapshot::decode(body)) catch {
          _ => None
        }
        service_snapshot.val = snapshot
        let intent = Some(@service.SupervisorRestartIntent::decode(manager)) catch {
          _ => None
        }
        manager_review.val = if intent is Some({ target: Manager, .. }) {
          intent
        } else {
          None
        }
        network_review.val = try {
          let reviewed = @service.SupervisorRestartIntent::decode(network)
          if reviewed.target is Network {
            Some(reviewed)
          } else {
            None
          }
        } catch {
          _ => None
        }
        let dns = snapshot is Some({ lan_dns: Some(_), .. })
        let dhcp = snapshot is Some({ lan_dhcp: Some(_), .. })
        let https = snapshot is Some({ https: Some(_), .. })
        let ntp = snapshot is Some({ ntp: Some(_), .. })
        disabled(ServiceRestartHttps, !https)
        disabled(ServiceRestartNtp, !ntp)
        disabled(ServiceRestartDns, !dns)
        disabled(ServiceRestartDhcp, !dhcp)
        disabled(ServiceRestartManager, manager_review.val is None)
        disabled(ServiceRestartNetwork, network_review.val is None)
        let unavailable = !dns &&
          !dhcp &&
          !https &&
          !ntp &&
          manager_review.val is None &&
          network_review.val is None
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
    if network_review.val is Some(intent) {
      open_service_review(Supervised(intent), ServiceRestartReviewNetwork)
    }
  })
  on_click(ServiceRestartManager, () => {
    if manager_review.val is Some(intent) {
      open_service_review(Supervised(intent), ServiceRestartReviewManager)
    }
  })
  on_click(ServiceRestartHttps, () => choose_service(Https))
  on_click(ServiceRestartNtp, () => choose_service(Ntp))
  on_click(ServiceRestartDns, () => choose_service(LanDns))
  on_click(ServiceRestartDhcp, () => choose_service(LanDhcp))
  on_click(ServiceRestartCancel, () => close_service_review())
  on_click(ServiceRestartConfirm, () => {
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
    service_snapshot.val = None
    manager_review.val = None
    network_review.val = None
    disabled(ServiceRestartManager, true)
    disabled(ServiceRestartNetwork, true)
    disabled(ServiceRestartHttps, true)
    disabled(ServiceRestartNtp, true)
    disabled(ServiceRestartDns, true)
    disabled(ServiceRestartDhcp, true)
    disabled(ServiceRestartRefresh, true)
    set_label(ServiceRestartFeedback, ServiceRestartSubmitting)
    service_ticket.val += 1
    service_submitting.val = true
    service_submit(
      path,
      result_path,
      body,
      (ok, message) => {
        service_submitting.val = false
        disabled(ServiceRestartRefresh, !service_ready.val)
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
