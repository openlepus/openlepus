///|
fn read_disk_sample(
  path : String,
  reply : FuncRef[(Int32, String) -> Unit],
) -> Unit = "browser" "readDiskSample"

///|
fn sample_message(status : Int32, body : String) -> String {
  match status {
    403 => tr(DiskDenied)
    409 => tr(Busy)
    200 =>
      match @rescue.Media::all().iter().find_first(m => m.code() == body) {
        Some(Unavailable) => tr(DiskUnsupportedProfile)
        Some(Unverified) => tr(DiskUnverified)
        Some(Blank) | None => tr(DiskUnavailable)
        Some(media) => locale.val.media_text(media)
      }
    _ => tr(DiskUnavailable)
  }
}

///|
fn bind_disk_sample() -> Unit {
  on_click(DiskSample, () => {
    disabled(DiskSample, true)
    text(DiskResult, tr(DiskSampling))
    read_disk_sample(@rescue.LINUX_MEDIA_PATH, (status, body) => {
      disabled(DiskSample, false)
      text(DiskResult, sample_message(status, body))
    })
  })
}
