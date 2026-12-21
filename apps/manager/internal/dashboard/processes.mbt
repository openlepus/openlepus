///|
/// Process observations are bounded and never contain command lines. A failed
/// read or deadline is unavailable, not an empty list.
async fn process_snapshot(
  busy : Ref[Bool],
  collect : async () -> Array[@model.ProcessObservation],
) -> String? {
  guard !busy.val else { return None }
  busy.val = true
  defer {
    busy.val = false
  }
  let observations = @async.with_timeout_opt(2000, collect) catch {
    err if @async.is_being_cancelled() => raise err
    _ => None
  }
  guard observations is Some(processes) else { return None }
  Some(@model.ProcessSnapshot::{ processes, }.encode()) catch {
    _ => None
  }
}
