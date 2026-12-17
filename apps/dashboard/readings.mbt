///|
/// One validated client snapshot for the whole page. Controls also observe
/// local transfer ownership until the device has received a command.
priv struct Readings {
  sample : @signals.Signal[@model.Values?]
  uploading : @signals.Signal[Bool]
  restarting : @signals.Signal[Bool]
  actions : () -> @ui.Actions
}

///|
fn Readings::Readings() -> Readings {
  let sample : @signals.Signal[@model.Values?] = @signals.signal(None)
  let uploading = @signals.signal(false)
  let restarting = @signals.signal(false)
  let actions = @signals.computed(() => {
    if restarting.get() {
      @ui.actions(None)
    } else {
      @ui.actions(sample.get(), uploading=uploading.get())
    }
  })
  { sample, uploading, restarting, actions, }
}

///|
fn Readings::publish(self : Readings, values : @model.Values?) -> Unit {
  self.sample.set(values)
}

///|
/// Select only this component's inputs. A gap clears the comparison baseline
/// without replacing the last displayed values or the operator's draft.
fn[T : Eq] Readings::observe(
  self : Readings,
  select : (@model.Values) -> T?,
  render : (T) -> Unit,
) -> () -> Unit {
  @signals.watch_immediate(() => self.sample.get().bind(select), (next, _) => {
    if next is Some(value) {
      render(value)
    }
  })
}

///|
fn[T : Eq] Readings::controls(
  self : Readings,
  select : (@ui.Actions) -> T,
  render : (T) -> Unit,
) -> () -> Unit {
  @signals.watch_immediate(() => select((self.actions)()), (next, _) => {
    render(next)
  })
}

///|
fn Readings::host(
  self : Readings,
  render : (@model.SystemStatus) -> Unit,
) -> () -> Unit {
  self.observe(
    values => {
      guard values
        is {
          hostname: Some(hostname),
          uptime_seconds: Some(uptime_seconds),
          memory: Some(memory),
          ..
        } else {
        return None
      }
      let status : @model.SystemStatus = {
        hostname,
        uptime_seconds,
        memory_total_bytes: memory.total_bytes,
        memory_available_bytes: memory.available_bytes,
      }
      Some(status)
    },
    render,
  )
}

///|
fn[T : Eq] Readings::network(
  self : Readings,
  select : (@model.NetworkSample) -> T,
  render : (T) -> Unit,
) -> () -> Unit {
  self.observe(values => values.network.map(select), render)
}

///|
fn[T : Eq] Readings::timed(
  self : Readings,
  select : (@model.NetworkSample, UInt64) -> T,
  render : (T) -> Unit,
) -> () -> Unit {
  self.observe(
    values => {
      guard values is { network: Some(network), uptime_seconds: Some(now), .. } else {
        return None
      }
      Some(select(network, now))
    },
    render,
  )
}
