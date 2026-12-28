///|
#borrow(pair)
extern "C" fn control_listen(
  pair : FixedArray[Int32],
  endpoint : Int32,
) -> Bool = "lepus_control_listen_for"

///|
extern "C" fn control_accept(fd : Int32) -> Int32 = "lepus_control_accept"

///|
extern "C" fn control_connect(endpoint : Int32) -> Int32 = "lepus_control_connect_for"

///|
extern "C" fn control_peer_pid(fd : Int32) -> Int32 = "lepus_control_peer_pid"

///|
/// Fixed endpoint names select an owner; they do not authorize a request.
#derive(Eq, Debug)
pub(all) enum ControlEndpoint {
  NetworkControl
  SupervisorControl
}

///|
fn ControlEndpoint::index(self : ControlEndpoint) -> Int32 {
  match self {
    NetworkControl => 0
    SupervisorControl => 1
  }
}

///|
#borrow(buffer)
extern "C" fn control_read(
  fd : Int32,
  buffer : FixedArray[Byte],
  size : UInt64,
  flags : Int32,
) -> Int64 = "recv"

///|
#borrow(buffer)
extern "C" fn send_bytes(
  fd : Int32,
  buffer : Bytes,
  size : UInt64,
  flags : Int32,
) -> Int64 = "send"

///|
fn control_write(fd : Int32, packet : Bytes) -> Int64 {
  send_bytes(
    fd,
    packet,
    packet.length().to_uint64(),
    MSG_DONTWAIT | MSG_NOSIGNAL,
  )
}

///|
/// A single-owner root-only local listener. Closing it leaves its socket
/// pathname for the next owner, which removes it under the exclusive lock.
struct ControlListener {
  mut fd : Int32
  mut lock : Int32
}

///|
/// The owner may poll this descriptor without consuming queued requests.
pub fn ControlListener::fd(self : ControlListener) -> Int32 {
  self.fd
}

///|
pub fn ControlListener::open() -> ControlListener? {
  ControlListener::open_for(NetworkControl)
}

///|
pub fn ControlListener::open_for(
  endpoint : ControlEndpoint,
) -> ControlListener? {
  let pair : FixedArray[Int32] = [-1, -1]
  if control_listen(pair, endpoint.index()) {
    Some({ fd: pair[0], lock: pair[1], })
  } else {
    None
  }
}

///|
pub fn ControlListener::close(self : ControlListener) -> Unit {
  if self.fd >= 0 {
    ignore(@linux.close_fd(self.fd))
    self.fd = -1
  }
  if self.lock >= 0 {
    ignore(@linux.close_fd(self.lock))
    self.lock = -1
  }
}

///|
struct ControlPeer {
  mut fd : Int32
}

///|
pub fn ControlPeer::fd(self : ControlPeer) -> Int32 {
  self.fd
}

///|
/// Read the kernel-supplied PID of a root peer. This identifies a process;
/// it does not establish role readiness or authorize an operator request.
pub fn ControlPeer::root_process_id(self : ControlPeer) -> Int32? {
  guard self.fd >= 0 else { return None }
  let pid = control_peer_pid(self.fd)
  if pid > 0 {
    Some(pid)
  } else {
    None
  }
}

///|
/// Nonblocking. The kernel-supplied peer UID must be root; a rejected peer
/// cannot submit data and does not terminate the listening owner.
pub fn ControlListener::accept(self : ControlListener) -> ControlPeer? raise {
  guard self.fd >= 0 else { fail("closed control listener") }
  match control_accept(self.fd) {
    -11 | -4 | -13 => None // EAGAIN, EINTR or rejected peer
    fd if fd >= 0 => Some({ fd, })
    _ => fail("control accept failed")
  }
}

///|
/// Both client and server independently require a kernel-reported root peer.
/// This does not replace Web operator authentication or target admission.
pub fn ControlPeer::connect() -> ControlPeer? {
  ControlPeer::connect_for(NetworkControl)
}

///|
pub fn ControlPeer::connect_for(endpoint : ControlEndpoint) -> ControlPeer? {
  let fd = control_connect(endpoint.index())
  if fd >= 0 {
    Some({ fd, })
  } else {
    None
  }
}

///|
pub fn ControlPeer::close(self : ControlPeer) -> Unit {
  if self.fd >= 0 {
    ignore(@linux.close_fd(self.fd))
    self.fd = -1
  }
}

///|
#derive(Eq, Debug)
pub(all) enum ControlRead {
  ControlIdle
  ControlClosed
  ControlInvalid
  ControlPacket(Bytes)
}

///|
/// One datagram is at most 512 bytes; an oversized or empty packet is never
/// interpreted as a valid prefix. The caller bounds idle peers and deadlines.
pub fn ControlPeer::receive(self : ControlPeer) -> ControlRead {
  if self.fd < 0 {
    return ControlClosed
  }
  let buffer = FixedArray::make(512, b'\x00')
  let n = control_read(
    self.fd,
    buffer,
    buffer.length().to_uint64(),
    MSG_DONTWAIT | MSG_TRUNC,
  )
  match n {
    n if n < 0L && receive_idle() => ControlIdle
    0L => ControlClosed
    length if length > 0L && length <= 512L =>
      ControlPacket(Bytes::from_array(buffer[:length.to_int()]))
    _ => ControlInvalid
  }
}

///|
/// A complete packet is sent atomically or rejected under backpressure.
pub fn ControlPeer::send(self : ControlPeer, packet : Bytes) -> Bool {
  guard self.fd >= 0 && packet.length() > 0 && packet.length() <= 512 else {
    return false
  }
  control_write(self.fd, packet) == packet.length().to_int64()
}
