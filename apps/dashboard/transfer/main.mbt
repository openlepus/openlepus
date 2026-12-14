///|
fn register(
  selected : FuncRef[(String, Int32) -> Unit],
  clicked : FuncRef[() -> Unit],
) -> Unit = "transfer" "init"

///|
fn byte(i : Int32) -> Int32 = "transfer" "byte"

///|
fn english() -> Bool = "transfer" "english"

///|
fn text(id : String, value : String) -> Unit = "transfer" "text"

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
) -> Unit = "transfer" "send"

///|
let path : Ref[String] = { val: "", }

///|
let pending : Ref[Bool] = { val: false, }

///|
pub fn busy() -> Bool {
  pending.val
}

///|
fn show(state : @rescue.Transfer) -> Unit {
  text("update-result", state.message(english=english()))
}

///|
fn selected(name : String, size : Int32) -> Unit {
  text("filename", name)
  text("image-info", "")
  text("update-result", "")
  progress(-1)
  guard size >= 768 else { return }
  let buf = FixedArray::make(512, b'\x00')
  for i in 0..<512 {
    buf[i] = byte(i).to_byte()
  }
  let header = Bytes::from_array(buf[:])
  let streaming = @rescue.StreamPlan::parse(header, size) is Some(_)
  guard streaming || @rescue.Bundle::update(header, size) is Some(_) else {
    return
  }
  let mut version = ""
  for i in 96..<136 {
    let n = byte(i)
    if n < 33 || n > 126 {
      break
    }
    version = version + n.unsafe_to_char().to_string()
  }
  let format = if streaming {
    "OLUP"
  } else if @rescue.Bundle::parse(header, size) is Some(_) {
    "OLIM"
  } else {
    "OLST"
  }
  let label = if version.is_empty() { format } else { version }
  text("image-info", "virt-a64 · \{label} · \{(size+1023)/1024} KiB")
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
    lock(state == Installed || state == Repaired)
    progress(
      if state == Installed || state == Repaired || code == "restarting" {
        100
      } else {
        -1
      },
    )
  }
  if !message.is_empty() {
    text("update-result", message)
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
  lock(true)
  sent(0)
  send(path.val, n => sent(n), (c, m, f) => received(c, m, f))
}

///|
pub fn bind(endpoint : String) -> Unit {
  path.val = endpoint
  register((n, s) => selected(n, s), () => start())
}
