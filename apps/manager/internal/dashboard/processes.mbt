///|
/// Process observations are bounded and never contain command lines. A failed
/// read or deadline is unavailable, not an empty list.
async fn process_snapshot(
  busy : Ref[Bool],
  collect : async () -> Array[@model.ProcessObservation],
) -> String? {
  diagnostic_snapshot(busy, () => {
    @model.ProcessSnapshot::{ processes: collect(), }.encode()
  })
}

///|
/// Keep one bounded procfs read in flight across process and socket requests.
async fn diagnostic_snapshot(
  busy : Ref[Bool],
  read : async () -> String,
) -> String? {
  guard !busy.val else { return None }
  busy.val = true
  defer {
    busy.val = false
  }
  @async.with_timeout_opt(2000, read) catch {
    err if @async.is_being_cancelled() => raise err
    _ => None
  }
}
