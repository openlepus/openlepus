///|
/// Pass decimal strings to Intl without rounding counters through a Double.
fn local_count(value : String) -> String {
  @browser.format_count(value)
}

///|
#derive(Eq)
priv enum DnsView {
  Absent
  Unavailable
  Expired(UInt64)
  Disabled
  Measured(@model.DnsObservation, @ui.Message)
}

///|
fn dns_view(
  net : @model.NetworkSample,
  now : UInt64,
  kind : @model.NetworkKind,
) -> DnsView {
  guard net.dns is Some(dns) else { return Absent }
  if kind == Wireless &&
    dns.wireless is None &&
    net.wireless is None &&
    net.wireless_subnet is None {
    return Absent
  }
  guard net.controller == Some(Current) && net.evidence is Some(clock) else {
    return Unavailable
  }
  let observation = match kind {
    Wired => dns.wired
    Wireless =>
      match clock.radio_state(net.controller, net.wireless_request, now).0 {
        Absent => return Absent
        Disabled => return Disabled
        Unknown | Unready => return Unavailable
        Ready => dns.wireless
      }
  }
  guard observation is Some(sample) else { return Unavailable }
  match clock.freshness(sample.at, now) {
    Unknown => return Unavailable
    Stale(seconds) => return Expired(seconds)
    Fresh(_) => ()
  }
  if sample.readiness == Disabled {
    return Disabled
  }
  // The WAN lease can expire before the next worker report. Neither a
  // local probe nor a cache hit can renew the last upstream result.
  let upstream : @ui.Message = if sample.local_only {
    DnsLocalOnly
  } else if !sample.has_resolver ||
    (
      kind == Wired &&
      uplink_view(net, clock.sampled_at.max(now)).resolver is None
    ) {
    DnsNoResolver
  } else if sample.upstream_at is Some(at) &&
    clock.freshness(at, now) is Fresh(_) {
    DnsUpstream(sample.upstream)
  } else {
    DnsUpstream(None)
  }
  Measured(sample, upstream)
}

///|
fn display_dns(kind : @model.NetworkKind, view : DnsView) -> Unit {
  let (state, label) : (String, @ui.Message) = match view {
    Absent => ("absent", DnsUnavailable)
    Unavailable => ("unknown", DnsUnavailable)
    Expired(age) => ("unknown", EvidenceStale(seconds=age.to_string()))
    Disabled => ("unknown", DnsLocal(Disabled))
    Measured(sample, _) =>
      (
        if sample.local_only {
          "local"
        } else {
          "measured"
        },
        DnsLocal(sample.readiness),
      )
  }
  attr(DnsPanel(kind), "data-state", state)
  let local_down = label is DnsLocal(TimedOut | Drifted)
  attr(
    DnsLocal(kind),
    "data-state",
    if local_down {
      "down"
    } else {
      "neutral"
    },
  )
  let upstream = match view {
    Measured(_, result) => Some(result)
    _ => None
  }
  localized(DnsUpstream(kind), () => upstream.map(tr).unwrap_or(""))
  let upstream_down = upstream
    is Some(
      DnsNoResolver
      | DnsUpstream(Some(Timeout | Servfail | Refused | OtherFailure)),
    )
  attr(
    DnsUpstream(kind),
    "data-state",
    if upstream_down {
      "down"
    } else {
      "neutral"
    },
  )
  localized(DnsLocal(kind), () => {
    let primary = tr(label)
    @widgets.dns_warning(
      "#" + @ui.Element::DnsPanel(kind).id() + " > summary",
      primary=if local_down { Some(primary) } else { None },
      upstream=if upstream_down { upstream.map(tr) } else { None },
    )
    primary
  })
  set_label(
    DnsPeriod(kind),
    if view is Measured(_, _) {
      DnsPeriod
    } else {
      DnsNoCounts
    },
  )
  for metric in @ui.dns_metrics() {
    let value : @widgets.DnsCounter = match view {
      Measured(sample, _) if !sample.local_only || !metric.uses_upstream() =>
        match metric.value(sample) {
          Some(count) => Count(count.to_string())
          None => NotReported
        }
      _ => Hidden
    }
    localized(DnsCount(kind, metric), () => {
      value.text(format=local_count, missing=tr(DnsNotReported))
    })
  }
}

///|
fn bind_dns() -> Unit {
  for kind in [@model.NetworkKind::Wired, Wireless] {
    ignore(
      @signals.watch_immediate(
        () => {
          readings.sample
          .get()
          .map(values => {
            guard values
              is { network: Some(net), uptime_seconds: Some(now), .. } else {
              return Unavailable
            }
            dns_view(net, now, kind)
          })
        },
        (view, previous) => {
          match (view, previous) {
            (Some(current), _) => display_dns(kind, current)
            (None, Some(Some(last))) if last != Absent =>
              display_dns(kind, Unavailable)
            _ => ()
          }
        },
      ),
    )
  }
}
