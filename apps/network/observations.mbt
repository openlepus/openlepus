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
fn associated(text : String, single~ : Bool = false) -> Array[String]? {
  let clients = []
  let mut current = None
  let mut record = false
  for line in text.split("\n") {
    if line.is_blank() {
      continue
    }
    if !line.contains("=") {
      guard (!single || !record) &&
        current is None &&
        @model.mac_address(line) is Some(mac) else {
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
  ap_readiness(radio_query(ApStatus)) catch {
    err if @async.is_being_cancelled() => raise err
    _ =>
      // Only absence of the actual process establishes a stopped AP.
      if access_point.pid() is Some(_) {
        Unknown
      } else if enabled {
        Unready
      } else {
        Disabled
      }
  }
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
    associated(radio_query(Stations)) catch {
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
