///|
#derive(Eq, Debug)
pub(all) enum Subnet {
  Lan
}

///|
/// Each role on the LAN has its own strictly increasing generation within
/// one network controller. A retry keeps its generation and gets a new PID.
#derive(Eq, Debug)
pub(all) struct Intent {
  role : Role
  subnet : Subnet
  generation : Int64
  enabled : Bool
}

///|
#borrow(pair)
extern "C" fn socket_pair(
  domain : Int32,
  kind : Int32,
  protocol : Int32,
  pair : FixedArray[Int32],
) -> Int32 = "socketpair"

///|
fn packet_pair(pair : FixedArray[Int32]) -> Bool {
  // Linux AF_UNIX, SOCK_SEQPACKET | SOCK_NONBLOCK | SOCK_CLOEXEC.
  socket_pair(1, 5 | 0x800 | 0x80000, 0, pair) == 0
}

///|
extern "C" fn shutdown(fd : Int32, how : Int32) -> Int32 = "shutdown"

///|
const SHUT_RD = 0

///|
const SHUT_WR = 1

///|
extern "C" fn seal_sender() -> Int32 = "lepus_claim_sender"

///|
// PID 1 passes fd 3. Only expose it after verifying the peer and sealing
// the descriptor against exec. The controller holds it until process exit.
let publisher : Ref[Int32?] = Ref(None)

///|
fn claim_sender() -> Bool {
  guard parent_pid() == 1 else { return false }
  let fd = seal_sender()
  guard fd >= 0 else { return false }
  publisher.val = Some(fd)
  true
}

///|
// Linux x86-64 and ARM64 use 64-bit size_t and ssize_t. Both calls borrow
// the three native words only until the nonblocking operation returns.
#borrow(frame)
extern "C" fn send(
  fd : Int32,
  frame : FixedArray[Int64],
  size : UInt64,
  flags : Int32,
) -> Int64 = "lepus_intent_send"

///|
#borrow(frame)
extern "C" fn receive_packet(
  fd : Int32,
  frame : FixedArray[Int64],
  capacity : UInt64,
  flags : Int32,
) -> Int64 = "lepus_intent_receive"

///|
// Return the full datagram length so neither reader accepts a truncated prefix.
const MSG_TRUNC = 0x20

///|
fn receive_idle() -> Bool {
  @linux.last_errno() is (11 | 4) // EAGAIN or EINTR
}

///|
const MSG_DONTWAIT = 0x40

///|
const MSG_NOSIGNAL = 0x4000

///|
fn send_frame(fd : Int32, frame : FixedArray[Int64]) -> Bool {
  let size = frame.length().to_int64() * 8L
  send(fd, frame, size.reinterpret_as_uint64(), MSG_DONTWAIT | MSG_NOSIGNAL) ==
  size
}

///|
fn Intent::send(self : Intent, fd : Int32) -> Bool {
  guard fd >= 0 && self.generation > 0L else { return false }
  let key = match (self.subnet, self.role) {
    (Lan, Dhcp) => 1L
    (Lan, Dns) => 2L
    (Lan, Network | Manager | Ntp) => return false
  }
  send_frame(fd, [key, self.generation, if self.enabled { 1L } else { 0L }])
}

///|
/// Only the admitted controller has a publisher. A full or closed channel
/// fails immediately. Delivery does not imply acceptance by PID 1.
pub fn Intent::publish(self : Intent, spec : Spec) -> Bool {
  spec.role == Network &&
  spec.layout.direct_workers() &&
  publisher.val is Some(fd) &&
  self.send(fd)
}

///|
/// PID 1 drops its copy of the sender immediately after each spawn attempt.
struct Inbox {
  mut reader : Int32
  mut writer : Int32
}

///|
pub fn Inbox::channel() -> Inbox? {
  let pair : FixedArray[Int32] = [-1, -1]
  guard packet_pair(pair) else { return None }
  Some({ reader: pair[0], writer: pair[1], })
}

///|
pub fn Inbox::open() -> Inbox? {
  guard Inbox::channel() is Some(inbox) else { return None }
  // Only the controller inherits a writer. Disable the reverse path before spawn.
  guard shutdown(inbox.reader, SHUT_WR) == 0 &&
    shutdown(inbox.writer, SHUT_RD) == 0 else {
    inbox.close()
    return None
  }
  Some(inbox)
}

///|
pub fn Inbox::fd(self : Inbox) -> Int32 {
  self.reader
}

///|
pub fn Inbox::sender(self : Inbox) -> Int32 {
  self.writer
}

///|
pub fn Inbox::seal(self : Inbox) -> Unit {
  if self.writer >= 0 {
    ignore(@linux.close_fd(self.writer))
    self.writer = -1
  }
}

///|
pub fn Inbox::close(self : Inbox) -> Unit {
  self.seal()
  if self.reader >= 0 {
    ignore(@linux.close_fd(self.reader))
    self.reader = -1
  }
}

///|
#derive(Eq, Debug)
pub(all) enum Delivery {
  Idle
  Closed
  Update(Intent)
}

///|
/// A malformed packet invalidates this session. No prefix of the frame
/// can be interpreted as a worker launch or as authority to retry.
pub fn Inbox::receive(self : Inbox) -> Delivery {
  let frame : FixedArray[Int64] = [0L, 0L, 0L]
  let capacity = frame.length().to_uint64() * 8UL
  match receive_packet(self.reader, frame, capacity, MSG_DONTWAIT | MSG_TRUNC) {
    n if n < 0L && receive_idle() => return Idle
    24L => ()
    _ => return Closed
  }
  let role = match frame[0] {
    1L => Role::Dhcp
    2L => Role::Dns
    _ => return Closed
  }
  guard frame[1] > 0L && frame[2] is (0L | 1L) else { return Closed }
  Update({ role, subnet: Lan, generation: frame[1], enabled: frame[2] == 1L, })
}
