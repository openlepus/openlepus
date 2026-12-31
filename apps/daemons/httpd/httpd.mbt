///|
/// The controller supplies one canonical LAN address. In particular, a
/// missing address must never turn into a wildcard listener.
fn listener(address : String) -> @socket.Addr raise {
  @runtime.endpoint(address[:], 443)
}

///|
/// Bind and load the device credentials before relinquishing privileges.
/// The controller receives readiness only after that transition succeeds.
pub async fn run() -> Unit {
  let (address, drop_privileges) = @roles.enter_httpd()
  let bind = listener(address)
  let tls = @transport.Server::new(
    @fs.read_text("/etc/admin.crt"),
    @fs.read_text("/etc/admin.key"),
  )
  let mut trace_first = @fs.exists("/etc/https-trace")
  let server = @socket.TcpServer(bind, reuse_addr=true)
  defer server.close()
  // The role lock covers publication. An interrupted launch must not leave
  // a partial PID that prevents a later controller from repairing the role.
  @runtime.publish_pid("/run/https.pid", suffix=".new", newline=true)
  let record = @channel.publish(address)
  defer @channel.unregister(record)
  drop_privileges()
  // The controller consumes stdout once and then closes its pipe.
  if @roles.supervised_lan() is Some(_) {
    guard @roles.endpoint_ready(Https) else {
      fail("HTTPS supervisor disconnected")
    }
  } else {
    @stdio.stdout.write(b"https ready\n")
  }
  server.run_forever(max_connections=32, socket => {
    let trace = trace_first
    trace_first = false
    if trace {
      @stdio.stderr.write(b"OLHTTPS stage=accept\n") catch {
        _ => ()
      }
    }
    tls.serve(socket, trace~, stream => {
      if trace {
        @stdio.stderr.write(b"OLHTTPS stage=tls\n") catch {
          _ => ()
        }
      }
      @proxy.serve(stream, address)
    })
  })
}
