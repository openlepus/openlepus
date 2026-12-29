///|
pub const WAN_HEADING = ".ui-port:has(#wan-ip) h2"

///|
/// Attach a warning to the visible heading even if the details are closed.
pub fn panel_warning(selector : String, reason : String) -> Unit {
  let node = @browser.select(selector)
  guard node.exists() else { return }
  if reason.is_empty() {
    node.remove_attr("aria-description")
    if node.matches("h2") {
      node.remove_attr("tabindex")
    }
  } else {
    node.set_attr("aria-description", reason)
    if node.matches("h2") {
      node.set_attr("tabindex", "0")
    }
  }
}
