///|
fn register(
  selected : FuncRef[(String, Int32) -> Unit],
  clicked : FuncRef[() -> Unit],
  header_start : Int32,
  header_end : Int32,
  input : String,
  install : String,
  progress : String,
) -> Unit = "transfer" "init"

///|
fn byte(i : Int32) -> Int32 = "transfer" "byte"

///|
fn english() -> Bool = "transfer" "english"

///|
fn dom_text(id : String, value : String) -> Unit = "transfer" "text"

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
fn progress(percent : Int32) -> Unit = "transfer" "progress"

///|
fn lock(busy : Bool) -> Unit = "transfer" "lock"

///|
fn authorized() -> Bool = "transfer" "authorized"

///|
fn send(
  path : String,
  sent : FuncRef[(Int32) -> Unit],
  received : FuncRef[(String, String, Bool) -> Unit],
  receipt : FuncRef[(String) -> Unit],
) -> Unit = "transfer" "send"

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
fn selected(name : String, size : Int32) -> Unit {
  (present.val)(Filename, lang => {
    if name.is_empty() {
      lang.text(ChooseFile)
    } else {
      name
    }
  })
  text(ImageInfo, "")
  text(UpdateResult, "")
  progress(-1)
  guard size >= @rescue.SIGNED_HEADER_BYTES else { return }
  let buf = FixedArray::make(@rescue.SECTOR_BYTES, b'\x00')
  for i in 0..<buf.length() {
    buf[i] = byte(i).to_byte()
  }
  let header = Bytes::from_array(buf[:])
  let streaming = @rescue.StreamPlan::parse(header, size) is Some(_)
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
  text(ImageInfo, "virt-a64 · \{label} · \{(size+1023)/1024} KiB")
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
  guard !pending.val else { return }
  guard authorized() else {
    show(Denied)
    return
  }
  pending.val = true
  (changed.val)(true)
  sent(0)
  send(path.val, n => sent(n), (c, m, f) => received(c, m, f), id => {
    (receipt.val)(id)
  })
}

///|
pub fn bind(
  endpoint : String,
  on_display~ : (@ui.FirmwareElement, (@ui.Locale) -> String) -> Unit = display,
  on_busy~ : (Bool) -> Unit = lock,
  on_receipt~ : (String) -> Unit = _ => (),
) -> Unit {
  present.val = on_display
  receipt.val = on_receipt
  path.val = endpoint
  changed.val = on_busy
  register(
    (n, s) => selected(n, s),
    () => start(),
    @rescue.SIGNATURE_BYTES,
    @rescue.SIGNED_HEADER_BYTES,
    @ui.FirmwareElement::Bundle.id(),
    @ui.FirmwareElement::Install.id(),
    @ui.FirmwareElement::UploadProgress.id(),
  )
}
