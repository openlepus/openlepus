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
priv struct Server {
  listen : @socket.Addr
  records : Array[@dns.Record]
  local_only : Bool
  forwarder : @dns.Forwarder
  exchanges : @async.Semaphore
  pending : Array[(@dns.Attempt, @async.Task[@dns.Step])]
}

///|
async fn Server::answer(self : Server, packet : Bytes, tcp~ : Bool) -> Bytes? {
  match @dns.parse(packet) {
    Ignore => None
    Respond(reply) => Some(reply)
    Ask(q) => {
      // A temporarily missing lease does not change the wired service's
      // capabilities. A local-only listener never advertises recursion.
      let recursive = !self.local_only
      if q.answer_local(self.records[:], tcp~, recursive~) is Some(answer) {
        return Some(answer)
      }
      guard recursive && (q.flags & 0x0100) != 0 else {
        return Some(q.error(5, recursive~))
      }
      self.forward(q, tcp)
    }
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
          self.answer(packet, tcp=false) is Some(reply) else {
          return
        }
        @async.with_timeout(WRITE_MS, () => {
          write.acquire()
          defer write.release()
          if self.forwarder.generation() == generation {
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
    if self.answer(packet, tcp=true) is Some(reply) {
      @async.with_timeout(WRITE_MS, () => {
        if self.forwarder.generation() == generation {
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
  ready : async (@dns.Forwarder) -> Unit,
  local_only~ : Bool = false,
) -> Unit {
  guard listen.ip is Ipv4(ip) &&
    ip != 0U &&
    !listen.ip.is_multicast() &&
    (!local_only || upstream is None) &&
    records.length() <= 64 &&
    @dns.Forwarder::new(upstream, 128, INFLIGHT, 1000L) is Some(forwarder) else {
    fail("invalid DNS server configuration")
  }
  let udp = @socket.UdpServer(listen)
  defer udp.close()
  let address = udp.local_addr()
  let tcp = @socket.TcpServer(address, reuse_addr=true)
  defer tcp.close()
  let server : Server = {
    listen: address,
    records: records.copy(),
    local_only,
    forwarder,
    exchanges: @async.Semaphore(INFLIGHT),
    pending: [],
  }
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => server.datagrams(udp))
    group.spawn_bg(no_wait=true, () => {
      tcp.run_forever(max_connections=TCP_CLIENTS, allow_failure=true, stream => {
        server.client(stream)
      })
    })
    ready(forwarder)
  })
}
