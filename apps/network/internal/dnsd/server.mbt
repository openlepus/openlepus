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
  names : LeaseNames?
  local_only : Bool
  forwarder : @dns.Forwarder
  exchanges : @async.Semaphore
  pending : Array[(@dns.Attempt, @async.Task[@dns.Step])]
}

///|
/// Keep the parsed question only while a dynamic LAN response is queued.
priv enum PendingReply {
  Fixed(Bytes)
  Leased(Bytes, @dns.Query, UInt64, tcp~ : Bool)
}

///|
/// Check after acquiring the writer. A lease change can turn an address
/// into a name error or vice versa. Refresh once against the current index,
/// without forwarding, waiting or counting the question again.
fn Server::for_write(
  self : Server,
  pending : PendingReply,
  generation : UInt64,
) -> Bytes? {
  guard self.forwarder.generation() == generation else { return None }
  match pending {
    Fixed(reply) => Some(reply)
    Leased(reply, q, version, tcp~) =>
      if self.names is Some(names) && names.generation() == version {
        Some(reply)
      } else {
        self.answer_local(q, tcp~)
      }
  }
}

///|
async fn Server::answer(
  self : Server,
  packet : Bytes,
  tcp~ : Bool,
) -> PendingReply? {
  match @dns.parse(packet) {
    Ignore => None
    Respond(reply) => Some(Fixed(reply))
    Ask(q) => {
      // A temporarily missing lease does not change the wired service's
      // capabilities. A local-only listener never advertises recursion.
      let recursive = !self.local_only
      let generation = if q.is_lan() {
        self.names.map(names => names.generation())
      } else {
        None
      }
      if self.answer_local(q, tcp~) is Some(answer) {
        // Exclude the fixed service readiness transaction on both links.
        if !(q.qclass == 1 &&
          q.qtype == 16 &&
          q.name == b"\x05ready\x09openlepus\x04test\x00") {
          self.forwarder.local_question(hit=answer[6] != 0 || answer[7] != 0)
        }
        return Some(
          match generation {
            Some(version) => Leased(answer, q, version, tcp~)
            None => Fixed(answer)
          },
        )
      }
      guard recursive && (q.flags & 0x0100) != 0 else {
        self.forwarder.local_question(hit=false)
        return Some(Fixed(q.error(5, recursive~)))
      }
      self.forward(q, tcp).map(reply => Fixed(reply))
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
          self.answer(packet, tcp=false) is Some(pending) else {
          return
        }
        @async.with_timeout(WRITE_MS, () => {
          write.acquire()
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
  ready : async (@dns.Forwarder) -> Unit,
  local_only~ : Bool = false,
  lease_names~ : Bool = false,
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
    records: records.copy(),
    names: if lease_names && !local_only {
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
    if server.names is Some(names) {
      group.spawn_bg(no_wait=true, () => names.watch(address))
    }
    group.spawn_bg(no_wait=true, () => server.datagrams(udp))
    group.spawn_bg(no_wait=true, () => {
      tcp.run_forever(max_connections=TCP_CLIENTS, allow_failure=true, stream => {
        server.client(stream)
      })
    })
    ready(forwarder)
  })
}
