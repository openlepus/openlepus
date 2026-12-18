///|
/// The controller supplies one canonical LAN address. In particular, a
/// missing address must never turn into a wildcard listener.
fn listener(address : String) -> @socket.Addr raise {
  let ip = @socket.IpAddr(address)
  guard ip is Ipv4(value) &&
    (value >> 24) is (1..<=223) &&
    value >> 24 != 127U &&
    ip.to_string() == address else {
    fail("invalid LAN address")
  }
  @socket.Addr(ip, 443)
}

///|
/// Bind and load the device credentials before relinquishing privileges.
/// The controller receives readiness only after that transition succeeds.
pub async fn run(address : String, drop_privileges : () -> Unit raise) -> Unit {
  let bind = listener(address)
  let tls = @transport.Server::new(
    @fs.read_text("/etc/admin.crt"),
    @fs.read_text("/etc/admin.key"),
  )
  let users = @fs.read_text("/etc/admin.users")
  let mut trace_first = @fs.exists("/run/https-trace")
  let server = @socket.TcpServer(bind, reuse_addr=true)
  defer server.close()
  // The role lock covers publication. An interrupted launch must not leave
  // a partial PID that prevents a later controller from repairing the role.
  let staging = "/run/https.pid.new"
  @fs.write_text(staging, "\{@linux.process_id()}\n", permission=0o600)
  @fs.rename(staging, "/run/https.pid", replace=true)
  drop_privileges()
  // The controller consumes stdout once and then closes its pipe.
  @stdio.stdout.write(b"https ready\n")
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
      @proxy.serve(stream, address, users)
    })
  })
}
