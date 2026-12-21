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
let proc_reply : FuncRef[(String) -> Unit] = body => {
  let source = @model.ProcSource::from_target(
    @model.PROC_PREFIX + value(ProcSource),
  )
  disabled(ProcRead, false)
  disabled(ProcSource, false)
  guard source is Some(source) else {
    text(ProcStatus, tr(ProcUnavailable))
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
  text(ProcStatus, source.path() + " · " + tr(status))
  show_proc_contents()
}

///|
fn on_change(id : String, action : FuncRef[() -> Unit]) -> Unit = "browser" "onChange"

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
    guard @model.ProcSource::from_target(target) is Some(source) else { return }
    disabled(ProcRead, true)
    disabled(ProcSource, true)
    disabled(ProcTail, true)
    if source == Directory {
      set_checked(ProcTail, false)
    }
    proc_contents.val = ""
    text(ProcOutput, "")
    text(ProcStatus, tr(Loading))
    diagnostic_read(target, proc_reply)
  })
}
