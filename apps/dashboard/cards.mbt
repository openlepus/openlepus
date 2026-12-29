///|
/// A composition can omit any sibling. All cards share the page's one
/// subscription and register their own observers just once, before connect.
fn mount(card : @ui.Card) -> Unit {
  match card {
    Throughput => bind_traffic()
    Interface(port) => {
      if port == Wan {
        listeners.on_clear(readings.timed(gateway_view, display_gateway))
      }
      let fields = @panels.port(port)
      labels.fields(fields, id => id.id())
      listeners.observe(
        fields,
        () => readings.sample.get().bind(v => port_view(v, port)),
        write_reading,
      )
    }
    Dns => bind_dns()
    Diagnostics => bind_diagnostics()
    Clients => bind_clients()
    Radio => bind_radio()
    Settings(Wired) => {
      bind_settings()
      listeners.on_clear(
        readings.network(
          net => {
            (
              net.settings,
              net.deadline,
              net.trial_id,
              net.controller,
              net.dhcp is Some(_),
              net.setup_lan,
            )
          },
          data => {
            update_settings(
              data.0,
              data.1,
              data.2,
              data.3 == Some(Current),
              data.4,
              data.5,
            )
          },
        ),
      )
    }
    Settings(Wireless) => {
      bind_wireless()
      ignore(
        readings.timed(
          (net, now) => {
            let absent = radio_view(net, now).state == Absent
            (
              net.wireless.map(s => { ..s, stations: [], }),
              net.controller,
              absent,
            )
          },
          data => {
            attr(
              Toggle(Wireless),
              "data-state",
              if data.2 {
                "absent"
              } else {
                "available"
              },
            )
            display_wireless(data.0, data.1 == Some(Current))
          },
        ),
      )
    }
    Settings(System) => {
      bind_update()
      bind_system_readings()
    }
    Device => {
      bind_copy()
      ignore(
        readings.observe(
          values => {
            guard values
              is { hostname: Some(name), uptime_seconds: Some(now), .. } else {
              return None
            }
            Some((name, now))
          },
          data => display_device(data.0, data.1),
        ),
      )
    }
    Memory => ignore(readings.observe(values => values.memory, display_memory))
    Trend => {
      bind_plot(
        @ui.Element::Plot.id(),
        seconds => chart.select(seconds),
        fraction => chart.inspect_at(fraction * @ui.PLOT_WIDTH.to_double()),
        key => plot_key(key),
      )
      ignore(readings.host(display_trend))
    }
  }
}

///|
fn display_device(hostname : String, uptime : UInt64) -> Unit {
  text(Hostname, hostname)
  disabled(Copy, false)
  localized(Uptime, () => duration(uptime))
  attr(Uptime, "data-seconds", uptime.to_string())
}

///|
fn display_memory(sample : @model.MemorySample) -> Unit {
  let total = sample.total_bytes
  let available = sample.available_bytes
  let used = total - available
  text(Total, memory(total))
  attr(Total, "data-bytes", total.to_string())
  text(Available, memory(available))
  attr(Available, "data-bytes", available.to_string())
  text(Used, memory(used))
  if total > 0UL {
    let rate = used.to_double() / total.to_double() * 100.0
    if has(Resources) {
      @browser.progress(@ui.Element::Bar.id(), (rate + 0.5).to_int())
    } else {
      attr(Bar, "stroke-dasharray", "\{rate} 100")
    }
    text(Percent, "\{(rate + 0.5).to_int()}%")
  } else {
    if has(Resources) {
      @browser.progress(@ui.Element::Bar.id(), -1)
    } else {
      attr(Bar, "stroke-dasharray", "0 100")
    }
    text(Percent, "—")
  }
}

///|
fn display_trend(sample : @model.SystemStatus) -> Unit {
  chart.history.record(clock_ms().to_int64(), sample)
  chart.render()
}

///|
fn bind_clients() -> Unit {
  on_click(LeaseToggle, () => {
    all_leases.val = !all_leases.val
    attr(LeaseToggle, "aria-expanded", all_leases.val.to_string())
    localized(LeaseToggle, () => {
      if all_leases.val {
        tr(Collapse)
      } else {
        tr(ShowAll)
      }
    })
  })
  ignore(
    readings.timed(
      (net, uptime) => {
        if net.controller == Some(Current) {
          locale
          .get()
          .service_notices(
            net.health,
            sampled_at=net.evidence.map(e => e.sampled_at).unwrap_or(uptime),
            uptime~,
          )
        } else {
          ""
        }
      },
      notices => text(ServiceHealth, notices),
    ),
  )
  ignore(readings.timed(lease_view, display_leases))
}

///|
let all_leases : Ref[Bool] = Ref(false)

///|
fn port_view(v : @model.Values, port : @ui.Port) -> @model.PortStatus? {
  guard v.network is Some(n) else { return None }
  if port == Lan {
    return Some(n.lan)
  }
  guard v.uptime_seconds is Some(now) else { return None }
  let address = uplink_view(n, now).address
    .map(ip => ip.cidr())
    .unwrap_or("—")
  Some({ ..n.wan, address, })
}

///|
fn write_reading(id : @ui.Element, reading : @panels.Reading) -> Unit {
  match reading {
    Address(ip) => text(id, ip)
    Counters(rx, tx) =>
      set_label(id, Traffic(rx=memory(count(rx)), tx=memory(count(tx))))
    Label(key) => set_label(id, key)
    Blank => text(id, "")
    Status(state, label) => {
      attr(id, "data-state", state)
      if id is Link(Wan) {
        localized(id, () => {
          let reason = tr(label)
          @widgets.panel_warning(
            @widgets.WAN_HEADING,
            if state == "down" {
              reason
            } else {
              ""
            },
          )
          reason
        })
      } else {
        set_label(id, label)
      }
    }
  }
}

///|
fn display_leases(view : LeaseView) -> Unit {
  let leases = view.leases
  let missing = view.epoch is None && leases.is_empty()
  text(LeaseCount, if missing { "—" } else { leases.length().to_string() })
  localized(LeaseEmpty, () => {
    if missing {
      tr(LeasesUnavailable)
    } else if leases.is_empty() {
      tr(NoLeases)
    } else {
      ""
    }
  })
  display_age(LeaseWhen, view.age)
  last_leases.val = Some(view)
  draw_leases(view)
}

///|
let last_leases : Ref[LeaseView?] = Ref(None)

///|
fn draw_leases(view : LeaseView) -> Unit {
  let leases = view.leases
  @widgets.lease_rows(leases.length(), i => {
    let lease = leases[i]
    (
      if lease.name.is_empty() {
        tr(Unknown)
      } else {
        lease.name
      },
      lease.address,
      lease.mac,
      lease_time(lease, view),
    )
  })
}

///|
fn count(value : String) -> UInt64 {
  @string.parse_uint64(value, radix=10) catch {
    _ => 0UL
  }
}
