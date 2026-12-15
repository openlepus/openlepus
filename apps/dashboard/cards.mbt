///|
/// A composition can omit any sibling. All cards share the page's one
/// subscription and register their own observers just once, before connect.
fn mount(card : @ui.Card) -> Unit {
  match card {
    Throughput => bind_traffic()
    Interface(Wan) => {
      ignore(
        readings.network(net => (net.controller, net.online), pair => {
          let (controller, online) = pair
          if controller == Some(Current) {
            text(Link(Wan), if online { tr(Online) } else { tr(Offline) })
            attr(Link(Wan), "data-state", if online { "up" } else { "down" })
          } else {
            text(Link(Wan), tr(LastKnown))
            attr(Link(Wan), "data-state", "unknown")
          }
        }),
      )
      ignore(readings.network(net => net.wan, port => display_port(Wan, port)))
    }
    Interface(Lan) =>
      ignore(readings.network(net => net.lan, port => display_port(Lan, port)))
    Clients => bind_clients()
    Settings(Wired) => {
      bind_settings()
      ignore(
        readings.network(net => (net.settings, net.deadline, net.controller), data => {
          update_settings(data.0, data.1, data.2 == Some(Current))
        }),
      )
    }
    Settings(Wireless) => {
      bind_wireless()
      ignore(
        readings.network(net => (net.wireless, net.controller), data => {
          display_wireless(data.0, data.1 == Some(Current))
        }),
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
  text(Uptime, duration(uptime))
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
    attr(Bar, "stroke-dasharray", "\{rate} 100")
    text(Percent, "\{(rate + 0.5).to_int()}%")
  } else {
    attr(Bar, "stroke-dasharray", "0 100")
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
    text(LeaseToggle, if all_leases.val { tr(Collapse) } else { tr(ShowAll) })
  })
  ignore(
    readings.network(
      net => if net.controller == Some(Current) { net.health } else { None },
      health => text(ServiceHealth, locale.val.service_notices(health)),
    ),
  )
  ignore(
    readings.timed(
      (net, uptime) => {
        (net.leases, if net.leases.is_empty() { 0UL } else { uptime })
      },
      data => display_leases(data.0, data.1),
    ),
  )
}

///|
let all_leases : Ref[Bool] = Ref(false)

///|
fn display_port(name : @ui.Port, port : @model.PortStatus) -> Unit {
  text(Ip(name), port.address)
  text(
    Flow(name),
    tr(Traffic(rx=memory(count(port.rx)), tx=memory(count(port.tx)))),
  )
}

///|
fn display_leases(leases : Array[@model.Lease], uptime : UInt64) -> Unit {
  text(LeaseCount, leases.length().to_string())
  text(LeaseEmpty, if leases.is_empty() { tr(NoLeases) } else { "" })
  let list = @ui.Element::Leases.id()
  trim_rows(list, leases.length())
  for i, lease in leases {
    let time = duration(count(lease.expires).max(uptime) - uptime)
    write_row(
      list,
      @ui.Element::LeaseRow.id(),
      i,
      if lease.name.is_empty() {
        tr(Unknown)
      } else {
        lease.name
      },
      lease.address,
      lease.mac,
      tr(TimeLeft(time~)),
    )
  }
}

///|
fn count(value : String) -> UInt64 {
  @string.parse_uint64(value, radix=10) catch {
    _ => 0UL
  }
}
