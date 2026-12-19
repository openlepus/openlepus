///|
async fn service_status() -> Unit {
  // Process existence is separate evidence from controller and service health.
  processes()
  let sample = @router.snapshot() catch {
    err if @async.is_being_cancelled() => raise err
    _ => None
  }
  match sample {
    Some(reading) if reading.state.controller == Some(Current) => {
      println("Controller observation: current")
      let now = @metrics.uptime_seconds()
      match reading.state.health {
        Some(health) =>
          for item in health {
            println(
              "Service \{@debug.to_string(item.service)}: \{health_condition(item, now)}, checked at \{item.at.map(t => t.to_string()).unwrap_or("unknown")} boot seconds, repairs \{item.repairs}",
            )
          }
        None => println("Service health: unavailable")
      }
    }
    Some(_) =>
      println("Controller observation: stale; service health unavailable")
    None =>
      println("Controller observation: unavailable; service health unavailable")
  }
}

///|
async fn logs() -> Unit {
  for writer in [@model.JournalWriter::Network, Manager] {
    let window = @journal.read(writer) catch {
      err if @async.is_being_cancelled() => raise err
      _ => None
    }
    match window {
      None => println("\{@debug.to_string(writer)}: history unavailable")
      Some(window) => {
        println(
          "\{@debug.to_string(writer)}: stale=\{window.stale}, evicted=\{window.evicted}, dropped=\{window.dropped}",
        )
        for entry in window.entries {
          // Exclude operation IDs and any raw private input.
          println(
            "\{entry.last} boot seconds: \{@debug.to_string(entry.subject)} \{@debug.to_string(entry.kind)} (count \{entry.count})",
          )
        }
      }
    }
  }
}

///|
fn health_condition(item : @model.ServiceStatus, now : UInt64) -> String {
  guard item.at is Some(at) && at <= now else { return "unknown" }
  guard now - at < @ui.service_lifetime(item.service) else { return "stale" }
  @debug.to_string(item.condition)
}
