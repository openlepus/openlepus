///|
let listeners_reply : FuncRef[(String) -> Unit] = body => {
  disabled(ListenerRefresh, false)
  let result = Some(@model.SocketSnapshot::decode(body)) catch { _ => None }
  guard result is Some(snapshot) else {
    text(ListenerRows, "")
    set_label(ListenerStatus, ListenerUnavailable)
    return
  }
  localized(ListenerStatus, () => {
    if snapshot.ipv6_available {
      tr(ListenerSnapshot)
    } else {
      tr(ListenerSnapshot) + " · " + tr(ListenerIPv4Only)
    }
  })
  let lines = snapshot.sockets.map(row => {
    let addr = if row.address.contains(":") {
      "[" + row.address + "]"
    } else {
      row.address
    }
    row.protocol.to_upper() + "\t" + addr + ":" + row.port.to_string()
  })
  localized(ListenerRows, () => {
    if lines.is_empty() {
      tr(ListenerEmpty)
    } else {
      tr(ListenerColumns) + "\n" + lines.join("\n")
    }
  })
}

///|
fn bind_listeners() -> Unit {
  on_click(ListenerRefresh, () => {
    disabled(ListenerRefresh, true)
    text(ListenerRows, "")
    set_label(ListenerStatus, ListenerLoading)
    diagnostic_read(@model.LISTENERS_PATH, listeners_reply)
  })
}
