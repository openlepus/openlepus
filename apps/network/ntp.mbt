///|
/// The controller's atomic upstream NTP snapshot. Each line is one IPv4
/// address tagged with the WAN role. The clock owner validates the whole
/// set before trusting any of it; an empty file revokes every source.
const WAN_NTP = "/run/wan.ntp"

///|
/// Publish at most four sources from DHCP option 42. Never resolve a name
/// here and never fall back to a public pool: a router without an offered
/// source stays unsynchronized rather than guessing one.
async fn set_ntp(servers : String?) -> Unit {
  let content = match servers {
    Some(list) => {
      let mut text = ""
      let mut count = 0
      for ip in list.split(" ") {
        if !ip.is_empty() && count < 4 {
          text += ip.to_owned() + "@wan\n"
          count += 1
        }
      }
      text
    }
    None => ""
  }
  // Every publication has a new identity, including A -> B -> A changes.
  let revision = @linux.BootTime.nanoseconds().to_string() +
    ":" +
    @linux.process_id().to_string()
  let tmp = WAN_NTP + ".tmp"
  @fs.write_text(tmp, "revision=" + revision + "\n" + content, permission=0o644)
  @fs.rename(tmp, WAN_NTP)
}
