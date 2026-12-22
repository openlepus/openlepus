///|
fn volume_text(path : String, reading : @model.FilesystemSpace?) -> String {
  let summary = match reading {
    None => tr(SpaceMissing)
    Some(row) =>
      tr(
        SpaceBytes(
          total=local_count(row.total_bytes.to_string()),
          free=local_count(row.free_bytes.to_string()),
          available=local_count(row.available_bytes.to_string()),
        ),
      )
  }
  path + " · " + summary
}

///|
let space_reply : FuncRef[(String) -> Unit] = body => {
  disabled(SpaceRefresh, false)
  let result = Some(@model.Filesystems::decode(body)) catch { _ => None }
  guard result is Some(sample) else {
    set_label(SpaceRows, SpaceUnavailable)
    return
  }
  localized(SpaceRows, () => {
    [
      volume_text("/", sample.root),
      volume_text("/state", sample.state),
      volume_text("/data", sample.data),
    ].join("\n\n")
  })
}

///|
fn bind_space() -> Unit {
  on_click(SpaceRefresh, () => {
    disabled(SpaceRefresh, true)
    set_label(SpaceRows, SpaceLoading)
    diagnostic_read(@model.FILESYSTEMS_PATH, space_reply)
  })
}
