///|
fn english() -> Bool {
  @browser.language() == "en"
}

///|
fn dom_text(id : String, value : String) -> Unit {
  let node = @browser.by_id(id)
  node.remove_attr("data-l-0")
  node.set_text(value)
}

///|
fn display(id : @ui.FirmwareElement, format : (@ui.Locale) -> String) -> Unit {
  dom_text(id.id(), format(if english() { En } else { ZhCN }))
}

///|
let present : Ref[(@ui.FirmwareElement, (@ui.Locale) -> String) -> Unit] = Ref(
  display,
)

///|
fn text(id : @ui.FirmwareElement, value : String) -> Unit {
  (present.val)(id, _ => value)
}

///|
fn dom_progress(id : String, percent : Int32) -> Unit {
  @browser.by_id(id).progress(percent)
}

///|
fn progress(percent : Int32) -> Unit {
  dom_progress(@ui.FirmwareElement::UploadProgress.id(), percent)
}

///|
let recovery_mode : Ref[Bool] = Ref(false)

///|
let allowed : Ref[Bool] = Ref(false)

///|
let locked : Ref[Bool] = Ref(false)

///|
let bindings : @browser.Scope = @browser.Scope::new()

///|
let preview : @browser.Scope = @browser.Scope::new()

///|
let uploading : @browser.Scope = @browser.Scope::new()

///|
let lifecycle : @browser.Scope = @browser.Scope::new()

///|
let generation : Ref[Int32] = Ref(0)

///|
fn controls() -> Unit {
  for id in [@ui.FirmwareElement::Install, Bundle, Approval, Approve] {
    if @browser.by_id(id.id()).exists() {
      @browser.by_id(id.id()).toggle_attr(
        "disabled",
        locked.val || pending.val || !allowed.val,
      )
    }
  }
}

///|
fn lock(busy : Bool) -> Unit {
  locked.val = busy
  controls()
}

///|
fn authorized() -> Bool {
  if !recovery_mode.val {
    return true
  }
  let code = @browser.by_id(@ui.FirmwareElement::Approval.id()).value()
  guard @browser.by_id(@ui.FirmwareElement::Approve.id()).checked() &&
    code.length() == 16 else {
    return false
  }
  for i in 0..<code.length() {
    if !(code[i] is ('a'..<='f') || code[i] is ('0'..<='9')) {
      return false
    }
  }
  true
}

///|
/// Firmware replies use newline-delimited ASCII result codes.
fn last_result(body : String) -> String {
  let mut end = body.length()
  while end > 0 && body[end - 1] is ('\n' | '\r' | ' ' | '\t') {
    end -= 1
  }
  let mut start = end
  while start > 0 && body[start - 1] != '\n' {
    start -= 1
  }
  body[start:end].to_owned()
}

///|
let path : Ref[String] = { val: "", }

///|
let pending : Ref[Bool] = { val: false, }

///|
let changed : Ref[(Bool) -> Unit] = Ref(lock)

///|
let receipt : Ref[(String) -> Unit] = Ref(_ => ())

///|
fn show(state : @rescue.Transfer) -> Unit {
  (present.val)(UpdateResult, lang => lang.transfer_text(state))
}

///|
fn selected(name : String, size : Int32, buffer : @browser.Buffer?) -> Unit {
  (present.val)(Filename, lang => {
    if name.is_empty() {
      lang.choose_file()
    } else {
      name
    }
  })
  text(ImageInfo, "")
  text(UpdateResult, "")
  progress(-1)
  guard size >= @rescue.SIGNED_HEADER_BYTES &&
    buffer is Some(buffer) &&
    buffer.size() >= @rescue.SECTOR_BYTES else {
    return
  }
  let buf = FixedArray::make(@rescue.SECTOR_BYTES, b'\x00')
  for i in 0..<buf.length() {
    buf[i] = buffer.byte(i).to_byte()
  }
  let header = Bytes::from_array(buf[:])
  let compact = @rescue.StreamPlan::parse(header, size, compact=true) is Some(_)
  let streaming = compact || @rescue.StreamPlan::parse(header, size) is Some(_)
  guard streaming || @rescue.Bundle::update(header, size) is Some(_) else {
    return
  }
  let mut version = ""
  for c in header[@rescue.RELEASE_START:@rescue.RELEASE_END] {
    guard c.to_int().to_char() is Some(ch) && ch >= '!' && ch <= '~' else {
      break
    }
    version = version + ch.to_string()
  }
  let format = if streaming {
    "OLUP"
  } else if @rescue.Bundle::parse(header, size) is Some(_) {
    "OLIM"
  } else {
    "OLST"
  }
  let label = if version.is_empty() { format } else { version }
  let board = if compact { "BPI-R3 · SD" } else { "virt-a64" }
  text(ImageInfo, "\{board} · \{label} · \{(size+1023)/1024} KiB")
}

///|
fn sent(percent : Int32) -> Unit {
  progress(percent)
  show(if percent == 100 { Waiting } else { Sending })
}

///|
fn received(code : String, message : String, complete : Bool) -> Unit {
  let state = @rescue.Transfer::parse(code)
  // A closed connection after a partial progress response is not completion.
  let state = if complete && (state == Writing || state == Verifying) {
    @rescue.Transfer::Interrupted
  } else {
    state
  }
  if complete {
    pending.val = false
    (changed.val)(state == Installed || state == Repaired)
    progress(
      if state is (Installed | Repaired | Restarting) {
        100
      } else {
        -1
      },
    )
  }
  if !message.is_empty() {
    text(UpdateResult, message)
  } else {
    show(state)
  }
}

///|
fn start() -> Unit {
  guard !pending.val && @browser.by_id(@ui.FirmwareElement::Bundle.id()).valid() else {
    return
  }
  if recovery_mode.val && !allowed.val {
    return
  }
  guard authorized() else {
    show(Denied)
    return
  }
  pending.val = true
  generation.val += 1
  preview.clear()
  (changed.val)(true)
  sent(0)
  let ticket = generation.val
  uploading.keep(
    @transport.upload(
      @browser.by_id(@ui.FirmwareElement::Bundle.id()).file(),
      path.val,
      if recovery_mode.val {
        @browser.by_id(@ui.FirmwareElement::Approval.id()).value()
      } else {
        ""
      },
      150000,
      (loaded, total, computable) => {
        if ticket == generation.val && computable && total > 0.0 {
          sent((loaded * 100.0 / total).to_int().clamp(min=0, max=100))
        }
      },
      (status, body, code, operation, complete) => {
        guard ticket == generation.val else { return }
        if recovery_mode.val {
          if complete || body.has_suffix("\n") {
            let code = if status == 0 { "" } else { last_result(body) }
            received(code, "", complete)
          }
        } else if complete {
          (receipt.val)(operation)
          received(code, if code.is_empty() { "" } else { body }, true)
        }
      },
    ),
  )
}

///|
fn mount() -> Unit {
  bindings.clear()
  bindings.keep(
    @browser.by_id(@ui.FirmwareElement::Bundle.id()).listen("change", _ => {
      guard !pending.val else { return }
      generation.val += 1
      let ticket = generation.val
      preview.clear()
      if recovery_mode.val {
        @browser.by_id(@ui.FirmwareElement::Approve.id()).set_checked(false)
      }
      let file = @browser.by_id(@ui.FirmwareElement::Bundle.id()).file()
      selected(file.name(), 0, None)
      guard file.size() > 0 else { return }
      preview.keep(
        file.read(@rescue.SIGNATURE_BYTES, @rescue.SIGNED_HEADER_BYTES, buffer => {
          if ticket == generation.val {
            selected(file.name(), file.size(), Some(buffer))
          }
        }),
      )
    }),
  )
  bindings.keep(
    @browser.by_id(@ui.FirmwareElement::Install.id()).listen("click", _ => {
      start()
    }),
  )
  if recovery_mode.val {
    allowed.val = !@browser.by_id(@ui.FirmwareElement::Install.id()).has_attr(
      "disabled",
    )
    bindings.keep(
      @transport.availability(enabled => {
        allowed.val = enabled
        controls()
      }),
    )
    controls()
  }
}

///|
pub fn suspend() -> Unit {
  generation.val += 1
  bindings.clear()
  preview.clear()
  uploading.clear()
  if pending.val {
    pending.val = false
    (changed.val)(false)
    show(Interrupted)
    progress(-1)
  }
}

///|
pub fn restore() -> Unit {
  if !path.val.is_empty() {
    mount()
  }
}

///|
pub fn bind(
  endpoint : String,
  recovery~ : Bool = false,
  on_display~ : (@ui.FirmwareElement, (@ui.Locale) -> String) -> Unit = display,
  on_busy~ : (Bool) -> Unit = lock,
  on_receipt~ : (String) -> Unit = _ => (),
) -> Unit {
  suspend()
  lifecycle.clear()
  present.val = on_display
  receipt.val = on_receipt
  path.val = endpoint
  changed.val = on_busy
  recovery_mode.val = recovery
  mount()
  if recovery {
    lifecycle.keep(@browser.page(_ => suspend(), restore))
  }
}
