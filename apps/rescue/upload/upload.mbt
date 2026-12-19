///|
#borrow(code)
extern "C" fn reserve(code : Bytes, length : Int32) -> Int32 = "reserve_upload"

///|
let current : Ref[@installer.Stream?] = { val: None, }

///|
extern "C" fn free_upload() -> Unit = "release_upload"

///|
fn release(stage~ : @rescue.Stage = Interrupted) -> Unit {
  if current.val is Some(stream) {
    stream.close()
    current.val = None
    free_upload()
    if stream.receipt_attempted && stage != Restarting {
      // A receipt settles the diagnosis immediately. If the write left no
      // trace, only a full scan can confirm that the disk is still blank.
      publish(stage, media=inspect_media(full=true))
    } else {
      publish(stage)
    }
  }
}

///|
extern "C" fn restart() -> Unit = "restart_board"

///|
fn interactive() -> Bool {
  true
}

///|
fn begin_upload(
  action : @rescue.Operation,
  code : Bytes,
  length : Int32,
) -> Int32 {
  let result = reserve(code, length)
  if result == 0 {
    current.val = Some(@installer.Stream::new(action, length))
    publish(Receiving)
  }
  result
}

///|
fn append(body : BytesView) -> Bool {
  guard current.val is Some(stream) else { return false }
  stream.append(body)
  if stream.progress is Some(percent) {
    publish(Writing(percent~))
  }
  true
}

///|
fn signal(data : Bytes) -> Bool {
  emit(data, data.length())
  send() == 0
}

///|
fn apply() -> Unit {
  guard current.val is Some(stream) else { return }
  guard signal(
    b"HTTP/1.0 200 OK\r\nContent-Type: text/plain\r\nCache-Control: no-store\r\nConnection: close\r\n\r\nreceived\n",
  ) else {
    return
  }
  publish(Verifying)
  let result = stream.finish(() => {
    publish(Activating)
    signal(b"verified\n")
  })
  release(
    stage=match result {
      0 => Restarting
      2 => Rejected
      3 | 4 => WrongDisk
      _ => Failed
    },
  )
  let code = match result {
    0 =>
      match stream.action {
        Install => b"installed\n"
        Repair => b"repaired\n"
      }
    2 => b"update_invalid\n"
    3 | 4 => b"wrong_disk\n"
    _ => b"update_failed\n"
  }
  ignore(signal(code))
  if result == 0 {
    close()
    restart()
  }
}

///|
fn resource(kind : Asset) -> Bytes {
  match kind {
    Bridge => bridge
    Wasm => wasm
  }
}
