///|
/// Bound progress traffic to twenty steps per image, even for small blocks.
/// The payload excludes signatures and the stream manifest.
fn write_progress(
  total : Int32,
  report : (@model.Maintenance) -> Unit,
) -> async (Int32) -> Unit noraise {
  let mut last = -1
  written => {
    let percent = @rescue.write_percent(written, total)
    if percent != last {
      last = percent
      report(Writing(percent~))
      // Reads can complete from a buffered request and disk writes are
      // synchronous. Give subscribers a turn at each published step.
      @async.pause()
    }
  }
}

///|
async fn write_upgrade(
  length : Int32?,
  source : &@io.BinaryReader,
  disk : UpdateDisk,
  current : @model.BootSlot,
  report : (@model.Maintenance) -> Unit,
) -> @model.SystemSlot? {
  if @env.get_env_var("OPENLEPUS_BOOT") == Some("uboot") {
    guard current is System(active) else { return None }
    let accepted = @async.with_timeout(UPLOAD_TIMEOUT_MS, () => {
      let ok = stream_update(length, source, disk, active, report)
      if !ok {
        // Finish the rejected request without retaining the remaining body.
        ignore(source.drop_all())
      }
      ok
    })
    guard accepted else { return None }
    return Some(active.other())
  }
  @async.with_timeout(UPLOAD_TIMEOUT_MS, () => {
    legacy_update(source, disk, current, report)
  })
}
