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
extern "C" fn intent_pair(pair : FixedArray[Int32]) -> Bool = "lepus_intent_pair"

///|
extern "C" fn claim_sender() -> Bool = "lepus_claim_sender"

///|
extern "C" fn publisher() -> Int32 = "lepus_publisher"

///|
extern "C" fn close(fd : Int32) -> Int32 = "close"

///|
#borrow(frame)
extern "C" fn send_frame(fd : Int32, frame : FixedArray[Int64]) -> Bool = "lepus_send_intent"

///|
#borrow(frame)
extern "C" fn read_frame(fd : Int32, frame : FixedArray[Int64]) -> Int32 = "lepus_receive_intent"

///|
fn Intent::send(self : Intent, fd : Int32) -> Bool {
  guard fd >= 0 && self.generation > 0L else { return false }
  let key = match (self.subnet, self.role) {
    (Lan, Dhcp) => 1L
    (Lan, Dns) => 2L
    (Lan, Network | Manager) => return false
  }
  send_frame(fd, [key, self.generation, if self.enabled { 1L } else { 0L }])
}

///|
/// Only the admitted controller has a publisher. A full or closed channel
/// fails immediately. Delivery does not imply acceptance by PID 1.
pub fn Intent::publish(self : Intent, spec : Spec) -> Bool {
  spec.role == Network && spec.layout.direct_workers() && self.send(publisher())
}

///|
/// PID 1 drops its copy of the sender immediately after each spawn attempt.
struct Inbox {
  mut reader : Int32
  mut writer : Int32
}

///|
pub fn Inbox::open() -> Inbox? {
  let pair : FixedArray[Int32] = [-1, -1]
  guard intent_pair(pair) else { return None }
  Some({ reader: pair[0], writer: pair[1], })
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
    ignore(close(self.writer))
    self.writer = -1
  }
}

///|
pub fn Inbox::close(self : Inbox) -> Unit {
  self.seal()
  if self.reader >= 0 {
    ignore(close(self.reader))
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
  match read_frame(self.reader, frame) {
    0 => Idle
    1 => {
      let role = match frame[0] {
        1L => Role::Dhcp
        2L => Role::Dns
        _ => return Closed
      }
      guard frame[1] > 0L && frame[2] is (0L | 1L) else { return Closed }
      Update({
        role,
        subnet: Lan,
        generation: frame[1],
        enabled: frame[2] == 1L,
      })
    }
    _ => Closed
  }
}
