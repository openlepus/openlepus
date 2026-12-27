///|
let proc_contents : Ref[String] = Ref("")

///|
fn show_proc_contents() -> Unit {
  let contents = proc_contents.val
  text(
    ProcOutput,
    if checked(ProcTail) {
      @model.last_lines(contents, 20)
    } else {
      contents
    },
  )
}

///|
fn kernel_lines(counts : @model.KernelCounts) -> String {
  let labels : Array[@ui.Message] = [
    KernelEmergency,
    KernelAlert,
    KernelCritical,
    KernelError,
    KernelWarning,
    KernelNotice,
    KernelInfo,
    KernelDebug,
  ]
  let lines = [tr(KernelLevels)]
  fn add(label : @ui.Message, n : Int32) -> Unit {
    lines.push(tr(label) + "  " + local_count(n.to_string()))
  }
  for i, label in labels {
    add(label, counts.levels[i])
  }
  add(KernelUnknown, counts.unknown)
  lines.push("")
  lines.push(tr(KernelEvents))
  add(KernelLinkUp, counts.link_up)
  add(KernelLinkDown, counts.link_down)
  add(KernelOom, counts.oom)
  add(KernelIo, counts.io_errors)
  lines.join("\n")
}

///|
let kernel_reply : (String) -> Unit = body => {
  disabled(ProcRead, false)
  disabled(ProcSource, false)
  let reading = @model.KernelSummary::decode(body) catch { _ => Unavailable }
  let status : @ui.Message = match reading {
    Snapshot(counts) => {
      localized(ProcOutput, () => kernel_lines(counts))
      KernelWindow
    }
    Empty => ProcEmpty
    Denied => ProcDenied
    Unavailable => ProcUnavailable
  }
  localized(ProcStatus, () => tr(KernelTitle) + " · " + tr(status))
}

///|
let proc_reply : (String) -> Unit = body => {
  let source = @model.ProcSource::from_target(
    @model.PROC_PREFIX + value(ProcSource),
  )
  disabled(ProcRead, false)
  disabled(ProcSource, false)
  guard source is Some(source) else {
    set_label(ProcStatus, ProcUnavailable)
    return
  }
  let reading = @model.ProcReading::decode(body) catch { _ => Unavailable }
  let status : @ui.Message = match reading {
    Content("") => ProcEmpty
    Content(contents) => {
      proc_contents.val = contents
      disabled(ProcTail, source == Directory)
      ProcSnapshot
    }
    Limited(contents) if source == Directory => {
      proc_contents.val = contents
      ProcLimited
    }
    Limited(_) | Unavailable => ProcUnavailable
    Denied => ProcDenied
    Missing => ProcMissing
    Oversized => ProcOversized
  }
  localized(ProcStatus, () => source.path() + " · " + tr(status))
  show_proc_contents()
}

///|
fn on_change(id : String, action : () -> Unit) -> Unit {
  listeners.keep(@browser.by_id(id).listen("change", _ => action()))
}

///|
fn bind_proc_files() -> Unit {
  on_change(@ui.Element::ProcSource.id(), () => {
    proc_contents.val = ""
    disabled(ProcTail, true)
    set_checked(ProcTail, false)
    text(ProcStatus, "")
    text(ProcOutput, "")
  })
  on_click(ProcTail, () => show_proc_contents())
  on_click(ProcRead, () => {
    let target = @model.PROC_PREFIX + value(ProcSource)
    let kernel = value(ProcSource) == @model.KERNEL_KEY
    let source = @model.ProcSource::from_target(target)
    guard kernel || source is Some(_) else { return }
    disabled(ProcRead, true)
    disabled(ProcSource, true)
    disabled(ProcTail, true)
    if kernel || source == Some(Directory) {
      set_checked(ProcTail, false)
    }
    proc_contents.val = ""
    text(ProcOutput, "")
    set_label(ProcStatus, Loading)
    diagnostic_read(target, if kernel { kernel_reply } else { proc_reply })
  })
}
