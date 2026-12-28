///|
#borrow(fd, value)
extern "C" fn rescue_socket_option(
  fd : @types.Fd,
  level : Int32,
  option : Int32,
  value : Bytes,
  size : UInt32,
) -> Int32 = "setsockopt"

///|
const TCP_CORK = 3

///|
const IPPROTO_TCP = 6

///|
#borrow(fd)
extern "C" fn finish_request(fd : @types.Fd, how : Int32) -> Int32 = "shutdown"

///|
const SHUT_WR = 1

///|
/// Two printable bytes and a newline per command. A slot is issued only
/// once per boot, so a late cancel cannot close a newer connection.
/// PID 1 gives children /dev/null on stdin. Use the console explicitly.
async fn rescue_console(
  source : String,
  resolver~ : String? = None,
  renew : async () -> Int64,
) -> Unit {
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
        // The host checks scan progress only after both renewal and a
        // fresh lookup through the renewed resolver have completed.
        if resolver is Some(server) {
          ignore(resolve_rescue(id, server))
        }
        println("wr renewed \{id} \{source} \{ms}")
      } else {
        slots[id] = Some(
          group.spawn(() => {
            defer println("wr end \{id}")
            let limit = if route == 6 || route == 8 { 30000 } else { 3000 }
            @async.with_timeout(limit, () => {
              rescue_request(source, resolver, id, route, bytes => {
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
/// Use the guest's libc resolver. The address check is an assertion, never
/// a fallback when the lookup fails. The host correlates it with one channel.
async fn resolve_rescue(id : Int32, server : String) -> @socket.Addr {
  guard @fs.read_text("/etc/resolv.conf") == "nameserver \{server}\n" else {
    fail("unexpected resolver configuration")
  }
  let start = @async.now()
  let target = @async.with_timeout(2000, () => {
    @socket.Addr::resolve("rescue.test", port=80, protocol=OnlyV4)
  })
  guard target == @socket.Addr::parse("10.0.2.15:80") else {
    fail("unexpected Rescue answer")
  }
  let elapsed = @async.now() - start
  println("wr resolved \{id} \{server} \{target.ip} \{elapsed}")
  target
}

///|
/// Restrict the browser to read-only firmware resources. Stream the original
/// status, headers and body, including each heartbeat, without HTTP replay.
async fn rescue_request(
  source : String,
  resolver : String?,
  id : Int32,
  route : Int32,
  emit : (BytesView) -> Unit,
) -> Unit {
  let paths = [
    "", "/", "/en", "/mark.webp", "/app.js", "/recovery.js", "/events", "", "",
  ]

  let (host, target) = match resolver {
    Some(server) => ("rescue.test", resolve_rescue(id, server))
    None => ("10.0.2.15", @socket.Addr::parse("10.0.2.15:80"))
  }
  let tcp = @socket.Tcp::connect(target)
  defer tcp.close()
  guard tcp.local_addr().ip == @socket.IpAddr(source) else {
    fail("unexpected Rescue source address")
  }
  // Keep the small HTTP request queued until shutdown sends it with FIN.
  // A separate write would let fast firmware close first.
  if route != 6 &&
    rescue_socket_option(
      tcp.fd(),
      IPPROTO_TCP,
      TCP_CORK,
      b"\x01\x00\x00\x00",
      4U,
    ) !=
    0 {
    fail("cannot cork Rescue HTTP request")
  }
  if route == 8 {
    tcp.write(
      @utf8.encode(
        "POST /check HTTP/1.1\r\nHost: \{host}\r\nAccept: application/json\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
      ),
    )
  } else {
    let value = if route == 6 {
      "Accept: text/event-stream"
    } else {
      "Connection: close"
    }
    tcp.write(
      @utf8.encode(
        "GET \{paths[route]} HTTP/1.1\r\nHost: \{host}\r\n\{value}\r\n\r\n",
      ),
    )
  }
  // Send FIN first on single-response requests so Linux owns TIME_WAIT.
  // Otherwise the next ephemeral port can still belong to lwIP on the peer.
  // The event stream stays duplex until the browser disconnects.
  if route != 6 && finish_request(tcp.fd(), SHUT_WR) != 0 {
    fail("cannot finish Rescue HTTP request")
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
