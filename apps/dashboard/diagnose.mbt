///|
#derive(Eq)
priv struct Finding {
  result : @ui.Message
  age : @model.Freshness
  advice : @ui.Message?
}

///|
let unknown_finding : Finding = {
  result: CheckResult(Unknown),
  age: Unknown,
  advice: None,
}

///|
/// Times come from the underlying checks. A host tick, local cache hit
/// or new connection never refreshes an old upstream result.
fn diagnose(
  check : @ui.Diagnostic,
  net : @model.NetworkSample,
  now : UInt64,
) -> Finding {
  guard net.controller == Some(Current) && net.evidence is Some(clock) else {
    return unknown_finding
  }
  let now = now.max(clock.sampled_at)
  fn reading(
    at : UInt64?,
    result : @ui.Message,
    advice : @ui.Message?,
  ) -> Finding {
    guard at is Some(at) else { return unknown_finding }
    let lifetime = match check {
      Health(service) => @ui.service_lifetime(service)
      _ => @model.EVIDENCE_LIFETIME_SECONDS
    }
    let age = clock.freshness(at, now, lifetime~)
    match age {
      Fresh(_) => { result, age, advice, }
      Stale(_) | Unknown => { ..unknown_finding, age, }
    }
  }
  match check {
    Uplink => {
      let link = uplink_view(net, now)
      if link.state is (Waiting | Expired) {
        return reading(
          Some(clock.sampled_at),
          WanSource(link.state),
          Some(CheckConnection),
        )
      }
      guard link.gateway is Some(gateway) else { return unknown_finding }
      let (result, age) = clock.gateway(gateway, now)
      match result {
        Reply => { result: GatewayReply, age, advice: None, }
        NoReply =>
          { result: NoGatewayReply, age, advice: Some(CheckConnection), }
        Unverified => { result: GatewayUnknown, age, advice: None, }
      }
    }
    LocalDns | Health(_) => {
      if check == LocalDns && net.dns is Some(dns) {
        guard dns.wired is Some(sample) else { return unknown_finding }
        return reading(
          Some(sample.at),
          DnsLocal(sample.readiness),
          if sample.readiness is (Drifted | TimedOut) {
            Some(CheckService)
          } else {
            None
          },
        )
      }
      let service : @model.NetworkService = match check {
        Health(service) => service
        _ => LanDhcpDns
      }
      if service is (WirelessDhcpDns | AccessPoint) {
        let (state, age) = clock.radio_state(
          net.controller,
          net.wireless_request,
          now,
        )
        if state == Absent {
          return { result: RadioAbsent, age, advice: None, }
        }
      }
      guard net.health is Some(health) &&
        health.iter().find_first(s => s.service == service) is Some(status) else {
        return unknown_finding
      }
      // The combined provider checks DNS and process ownership together.
      // A failed process check alone cannot identify a DNS fault.
      let result : @ui.Message = if check == LocalDns {
        match status.condition {
          Ready | TimedOut => DnsLocal(status.condition)
          _ => CheckResult(Unknown)
        }
      } else {
        CheckResult(status.condition)
      }
      reading(
        status.at,
        result,
        if status.condition is (Drifted | TimedOut) {
          Some(CheckService)
        } else {
          None
        },
      )
    }
    UpstreamDns => {
      if uplink_view(net, now).resolver is None {
        return reading(
          Some(clock.sampled_at),
          DnsNoResolver,
          Some(CheckResolver),
        )
      }
      guard net.dns is Some({ wired: Some(dns), .. }) else {
        return unknown_finding
      }
      guard dns.has_resolver &&
        !dns.local_only &&
        clock.freshness(dns.at, now) is Fresh(_) else {
        return unknown_finding
      }
      reading(
        dns.upstream_at,
        DnsUpstream(dns.upstream),
        if dns.upstream is Some(result) && result != Answer {
          Some(CheckResolver)
        } else {
          None
        },
      )
    }
    Store(kind) => {
      guard net.storage is Some(storage) else { return unknown_finding }
      let state = if kind == Wired { storage.wired } else { storage.wireless }
      // This is the status read at snapshot time, not a new disk write.
      reading(
        Some(clock.sampled_at),
        if state == Ready {
          NoSaveError
        } else {
          Storage(kind, state)
        },
        if state is (WriteFailed | SyncPending | RestoreFailed) {
          Some(CheckStorage)
        } else {
          None
        },
      )
    }
  }
}

///|
let diagnostics_open : @signals.Signal[Bool] = @signals.signal(false)

///|
fn bind_diagnostics() -> Unit {
  bind_network_probe()
  bind_processes()
  bind_listeners()
  bind_network_tables()
  bind_space()
  bind_proc_files()
  let checks = @ui.diagnostics()
  listeners.on_toggle(@ui.Element::Diagnostics.id(), open => {
    diagnostics_open.set(open)
    show_activity(open)
  })
  let findings = @signals.computed(() => {
    guard readings.sample.get()
      is Some({ network: Some(net), uptime_seconds: Some(now), .. }) else {
      return checks.map(_ => unknown_finding)
    }
    checks.map(check => diagnose(check, net, now))
  })
  // A compact warning stays visible while the operator edits elsewhere.
  // Expiring or recovering the failed check removes the warning in place.
  ignore(
    @signals.watch_immediate(
      () => {
        for i, row in findings() {
          if row.advice is Some(_) {
            return tr(
              match checks[i] {
                Uplink => WanAlert
                LocalDns | UpstreamDns => DnsAlert
                Health(_) => ServiceAlert
                Store(_) => StorageAlert
              },
            )
          }
        }
        ""
      },
      (alert, _) => text(DiagnosticAlert, alert),
    ),
  )
  ignore(
    @signals.watch_immediate(
      () => if diagnostics_open.get() { findings() } else { [] },
      (rows, _) => {
        if rows.is_empty() {
          return
        }
        let advice : Array[@ui.Message] = []
        for i, row in rows {
          let check = checks[i]
          set_label(DiagnosticResult(check), row.result)
          display_age(DiagnosticAge(check), row.age)
          attr(
            DiagnosticResult(check),
            "data-state",
            if row.advice is Some(_) {
              "down"
            } else {
              "neutral"
            },
          )
          if row.advice is Some(message) && !advice.contains(message) {
            advice.push(message)
          }
        }
        localized(DiagnosticAdvice, () => advice.map(tr).join(" "))
      },
    ),
  )
}
