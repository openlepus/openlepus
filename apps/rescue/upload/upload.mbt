///|
#borrow(code)
extern "C" fn reserve(code : Bytes, length : Int32) -> Int32 = "reserve_upload"

///|
let current : Ref[@installer.Stream?] = { val: None, }

///|
extern "C" fn free_upload() -> Unit = "release_upload"

///|
fn release() -> Unit {
  if current.val is Some(stream) {
    stream.close()
    current.val = None
    free_upload()
    let stage = observed.val.stage
    if stage != Restarting {
      let result : @rescue.Stage = if stage.busy() {
        Interrupted
      } else {
        stage
      }
      if stream.action == Install && stream.progress is Some(_) {
        // The receipt can change a blank disk into a resumable installation.
        publish(result, media=inspect_media())
      } else {
        publish(result)
      }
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
  publish(
    match result {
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
    release()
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
