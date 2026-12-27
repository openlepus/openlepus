///|
fn diagnostic_read(path : String, done : FuncRef[(String) -> Unit]) -> Unit {
  requests.keep(
    @transport.request("GET", path, "", 5000, 1048576, (status, body, _, _) => {
      done(if status >= 200 && status < 300 { body } else { "" })
    }),
  )
}

///|
let process_reply : FuncRef[(String) -> Unit] = body => {
  disabled(ProcessRefresh, false)
  let snapshot = Some(@model.ProcessSnapshot::decode(body)) catch { _ => None }
  guard snapshot is Some(snapshot) else {
    text(ProcessRows, "")
    set_label(ProcessStatus, ProcessUnavailable)
    return
  }
  set_label(ProcessStatus, ProcessSnapshot)
  let lines = snapshot.processes.map(item => {
    let p = item.process
    [
      p.pid,
      p.parent,
      p.rss_kib.map(n => n.to_string()).unwrap_or("—"),
      p.state,
      p.name,
      item.role.unwrap_or("—"),
    ].join("\t")
  })
  localized(ProcessRows, () => {
    if lines.is_empty() {
      tr(ProcessEmpty)
    } else {
      tr(ProcessColumns) + "\n" + lines.join("\n")
    }
  })
}

///|
fn bind_processes() -> Unit {
  on_click(ProcessRefresh, () => {
    disabled(ProcessRefresh, true)
    text(ProcessRows, "")
    set_label(ProcessStatus, ProcessLoading)
    diagnostic_read(@model.PROCESSES_PATH, process_reply)
  })
}
