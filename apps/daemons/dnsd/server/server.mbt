///|
const INFLIGHT = 32

///|
const UDP_TASKS = 48

///|
const TCP_CLIENTS = 16

///|
const TCP_REQUESTS = 32

///|
const FRAME_MS = 3000

///|
const WRITE_MS = 1000

///|
struct Server {
  listen : @socket.Addr
  clock : () -> Int64 raise
  records : Array[@dns.Record]
  names : LeaseNames?
  local_only : Bool
  forwarder : @dns.Forwarder
  exchanges : @async.Semaphore
  pending : Array[@async.Task[Unit]]
}

///|
/// The callback runs after UDP and TCP are bound to this address.
pub fn Server::local_addr(self : Server) -> @socket.Addr {
  self.listen
}

///|
pub fn Server::stats(self : Server) -> @dns.Stats {
  self.forwarder.stats()
}

///|
/// Invalidate before yielding. Only join tasks present at replacement,
/// leaving new exchanges free to use the listeners during cleanup.
pub async fn Server::replace(
  self : Server,
  resolver : String?,
  alternate? : String,
) -> Unit {
  self.forwarder.replace(resolver, alternate?)
  let retired = self.pending.copy()
  for task in retired {
    task.cancel()
  }
  for task in retired {
    // The request owner handles exchange errors. Preserve cancellation
    // of the control connection itself.
    ignore(task.wait()) catch {
      err if @async.is_being_cancelled() => raise err
      _ => ()
    }
  }
}

///|
/// Only LAN answers need a fresh clock sample after waiting for the writer.
fn Server::for_write(
  self : Server,
  pending : @dns.PendingReply,
  generation : UInt64,
) -> Bytes? {
  guard self.forwarder.generation() == generation else { return None }
  let leases = if pending is Leased(_, _, _, ..) {
    self.names.map(names => names.snapshot(self.clock))
  } else {
    None
  }
  pending.for_write(self.records[:], leases?)
}

///|
async fn Server::answer(
  self : Server,
  packet : Bytes,
  tcp~ : Bool,
) -> @dns.PendingReply? {
  let request = @dns.parse(packet)
  let leases = if request is Ask(q) && q.is_lan() && self.names is Some(names) {
    names.await_refresh()
    Some(names.snapshot(self.clock))
  } else {
    None
  }
  match
    self.forwarder.dispatch(
      request,
      self.records[:],
      tcp~,
      recursive=!self.local_only,
      leases?,
    ) {
    Drop => None
    Ready(reply) => Some(reply)
    Forward(q) => self.forward(q, tcp).map(reply => @dns.Fixed(reply))
  }
}

///|
/// A change may overtake an answer in the UDP writer queue. Yield the
/// socket during one refresh and revalidate under the lock before sending.
async fn Server::acquire_writer(
  self : Server,
  write : @async.Mutex,
  pending : @dns.PendingReply,
) -> Unit {
  write.acquire()
  if pending is Leased(_, _, version, ..) &&
    self.names is Some(names) &&
    names.refreshing &&
    version != names.version {
    write.release()
    names.await_refresh()
    write.acquire()
  }
}

///|
/// One reader and one writer per socket. Slow upstream attempts can occupy
/// fewer than all UDP slots, leaving room for local and cached answers.
async fn Server::datagrams(self : Server, socket : @socket.UdpServer) -> Unit {
  let slots = @async.Semaphore(UDP_TASKS)
  let write = @async.Mutex()
  @async.with_task_group(group => {
    for ;; {
      slots.acquire()
      let (packet, peer) = socket.recv(max_len=@dns.MAX_PACKET)
      let generation = self.forwarder.generation()
      group.spawn_bg(allow_failure=true, () => {
        defer slots.release()
        guard self.forwarder.generation() == generation &&
          self.answer(packet, tcp=false) is Some(pending) else {
          return
        }
        @async.with_timeout(WRITE_MS, () => {
          self.acquire_writer(write, pending)
          defer write.release()
          if self.for_write(pending, generation) is Some(reply) {
            socket.send(reply, peer)
          }
        })
      })
    }
  })
}

///|
/// Process frames in order without a user-space pipeline. The read budget
/// covers both the prefix and the body, including a client that stalls.
async fn Server::client(self : Server, stream : @socket.Tcp) -> Unit {
  for _ in 0..<TCP_REQUESTS {
    let packet = @async.with_timeout(FRAME_MS, () => read_frame(stream))
    let generation = self.forwarder.generation()
    if self.answer(packet, tcp=true) is Some(pending) {
      @async.with_timeout(WRITE_MS, () => {
        if self.for_write(pending, generation) is Some(reply) {
          stream.write(frame(reply))
        }
      })
    }
  }
}

///|
/// Bind both transports before announcing readiness. The callback owns the
/// resolver subscription. Its return, failure or cancellation joins all
/// outstanding reads, writes and upstream exchanges before closing listeners.
pub async fn serve(
  listen : @socket.Addr,
  records : Array[@dns.Record],
  upstream : String?,
  ready : async (Server) -> Unit,
  local_only~ : Bool = false,
  clock~ : () -> Int64 raise,
  watch? : async (LeaseNames, @socket.Addr) -> Unit,
  alternate? : String,
) -> Unit {
  guard listen.ip is Ipv4(ip) &&
    ip != 0U &&
    !listen.ip.is_multicast() &&
    (!local_only || upstream is None) &&
    records.length() <= 64 &&
    @dns.Forwarder::new(upstream, 128, INFLIGHT, 1000L, alternate?)
    is Some(forwarder) else {
    fail("invalid DNS server configuration")
  }
  let udp = @socket.UdpServer(listen)
  defer udp.close()
  let address = udp.local_addr()
  let tcp = @socket.TcpServer(address, reuse_addr=true)
  defer tcp.close()
  let server : Server = {
    listen: address,
    clock,
    records: records.copy(),
    names: if watch is Some(_) && !local_only {
      Some(LeaseNames::new())
    } else {
      None
    },
    local_only,
    forwarder,
    exchanges: @async.Semaphore(INFLIGHT),
    pending: [],
  }
  @async.with_task_group(group => {
    if server.names is Some(names) && watch is Some(subscribe) {
      group.spawn_bg(no_wait=true, () => subscribe(names, address))
    }
    group.spawn_bg(no_wait=true, () => server.datagrams(udp))
    group.spawn_bg(no_wait=true, () => {
      tcp.run_forever(max_connections=TCP_CLIENTS, allow_failure=true, stream => {
        server.client(stream)
      })
    })
    ready(server)
  })
}

///|
pub fn Server::upstreams(self : Server) -> (String?, String?) {
  self.forwarder.upstreams()
}
