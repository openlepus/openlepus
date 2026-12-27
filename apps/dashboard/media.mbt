///|
fn read_disk_sample(path : String, reply : (Int32, String) -> Unit) -> Unit {
  requests.keep(
    @transport.request("GET", path, "", 4000, 32, (status, body, _, _) => {
      reply(status, if status == 200 { body } else { "" })
    }),
  )
}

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
        Some(media) => locale.get().media_text(media)
      }
    _ => tr(DiskUnavailable)
  }
}

///|
fn bind_disk_sample() -> Unit {
  listeners.mount_action(@panels.sample_disk, path => {
    @browser.disable_action(@panels.sample_disk, true)
    set_label(DiskResult, DiskSampling)
    read_disk_sample(path, (status, body) => {
      @browser.disable_action(@panels.sample_disk, false)
      localized(DiskResult, () => sample_message(status, body))
    })
  })
}
