///|
fn ap_readiness(status : String) -> @model.RadioState {
  let mut result = None
  for line in status.split("\n") {
    if line.has_prefix("state=") {
      guard result is None else { return Unknown }
      result = match line {
        "state=ENABLED" => Some(@model.RadioState::Ready)
        "state=DISABLED" => Some(Unready)
        _ => return Unknown
      }
    }
  }
  result.unwrap_or(Unknown)
}

///|
/// A query can succeed with no stations. Reject incomplete records and
/// never reuse a previous MAC for a later station's authorization flags.
fn associated(text : String) -> Array[String]? {
  let clients = []
  let mut current = None
  let mut record = false
  for line in text.split("\n") {
    if line.is_blank() {
      continue
    }
    if !line.contains("=") {
      guard current is None && @model.mac_address(line) is Some(mac) else {
        return None
      }
      record = true
      current = Some(mac)
    } else if line.has_prefix("flags=") {
      guard current is Some(mac) else { return None }
      if line.contains("[ASSOC]") &&
        line.contains("[AUTHORIZED]") &&
        !clients.contains(mac) {
        clients.push(mac)
      }
      current = None
    } else if !record {
      return None
    }
  }
  if current is None {
    Some(clients)
  } else {
    None
  }
}

///|
async fn radio_state(enabled : Bool) -> @model.RadioState {
  if access_point.pid() is None {
    return if enabled { Unready } else { Disabled }
  }
  ap_readiness(query_ap("status"))
}

///|
/// Observations never replace intent, consume a confirmation or change
/// a deadline. A station list failure does not undo a successful AP check.
async fn report_radio(
  settings : @model.WirelessSettings,
  deadline : Int32,
  trial_id : String?,
  notice : @model.WirelessNotice,
) -> Unit {
  let at = @metrics.uptime_seconds()
  let state = @async.with_timeout(1000, () => radio_state(settings.enabled)) catch {
    err if @async.is_being_cancelled() => raise err
    _ => Unknown
  }
  let stations = if state == Ready {
    @async.with_timeout(1000, () => associated(query_ap("all_sta"))) catch {
      err if @async.is_being_cancelled() => raise err
      _ => None
    }
  } else {
    None
  }
  let status : @model.WirelessStatus = {
    ssid: settings.ssid,
    enabled: settings.enabled,
    stations: stations.unwrap_or([]),
    deadline,
    trial_id,
    notice,
  }
  let observation : @model.RadioObservation = {
    source: AccessPoint,
    at,
    state,
    stations_known: stations is Some(_),
  }
  @router.publish(Wireless(Some(status), observation))
}
