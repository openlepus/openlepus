///|
/// Two printable bytes and a newline per command. A slot is issued only
/// once per boot, so a late cancel cannot close a newer connection.
/// PID 1 gives children /dev/null on stdin. Use the console explicitly.
async fn rescue_console(source : String, renew : async () -> Int64) -> Unit {
  let tty = @fs.open("/dev/console", mode=ReadOnly)
  defer tty.close()
  @async.with_task_group(group => {
    let slots : FixedArray[@async.Task[Unit]?] = FixedArray::make(32, None)
    let mut issued = 0
    for ;; {
      let cmd = tty.read_exactly(3)
      let id = cmd[0].to_int() - 64
      let route = cmd[1].to_int() - 64
      guard id > 0 &&
        id < slots.length() &&
        route >= 0 &&
        route <= 8 &&
        cmd[2] == b'\n' else {
        fail("invalid console command")
      }
      if route == 0 {
        if slots[id] is Some(worker) {
          worker.cancel()
        }
        continue
      }
      guard id == issued + 1 else { fail("out of order command") }
      issued = id
      if route == 7 {
        let ms = renew()
        println("wr renewed \{id} \{source} \{ms}")
      } else {
        slots[id] = Some(
          group.spawn(() => {
            defer println("wr end \{id}")
            let limit = if route == 6 || route == 8 { 30000 } else { 3000 }
            @async.with_timeout(limit, () => {
              rescue_request(source, route, bytes => {
                println("wr data \{id} \{@hex.encode(bytes)}")
              })
            })
          }),
        )
      }
    }
  })
}

///|
/// Restrict the browser to read-only firmware resources. Stream the original
/// status, headers and body, including each heartbeat, without HTTP replay.
async fn rescue_request(
  source : String,
  route : Int32,
  emit : (BytesView) -> Unit,
) -> Unit {
  let paths = [
    "", "/", "/en", "/mark.webp", "/diagnostics.js", "/diagnostics.wasm", "/events",
  ]

  let tcp = @socket.Tcp::connect(@socket.Addr::parse("10.0.2.15:80"))
  defer tcp.close()
  guard tcp.local_addr().ip == @socket.IpAddr(source) else {
    fail("unexpected Rescue source address")
  }
  if route == 8 {
    tcp.write(
      b"POST /check HTTP/1.1\r\nHost: 10.0.2.15\r\nAccept: application/json\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
    )
  } else {
    let value = if route == 6 {
      "Accept: text/event-stream"
    } else {
      "Connection: close"
    }
    tcp.write(
      @utf8.encode(
        "GET \{paths[route]} HTTP/1.1\r\nHost: 10.0.2.15\r\n\{value}\r\n\r\n",
      ),
    )
  }
  let mut left = 262144
  while tcp.read() is Some(data) {
    guard data.length() <= left else { fail("oversized response") }
    left -= data.length()
    let mut p = 0
    while p < data.length() {
      let end = (p + 1024).min(data.length())
      emit(data[p:end])
      p = end
    }
  }
}
