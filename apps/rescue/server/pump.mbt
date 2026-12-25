///|
/// Optional profiles install MoonBit handlers at initialization. Only the
/// outer HTTP loop selects a request, including during long media scans.
let start_services : Ref[() -> Unit] = Ref(() => ())

///|
let stop_services : Ref[() -> Unit] = Ref(() => ())

///|
let after_input : Ref[() -> Unit] = Ref(() => ())

///|
let before_events : Ref[() -> Unit] = Ref(() => ())

///|
let before_receive : Ref[() -> Unit] = Ref(() => ())

///|
let consume_packet : Ref[(Int32) -> Bool] = Ref(_ => false)

///|
extern "C" fn run_timeouts() -> Unit = "run_timeouts"

///|
extern "C" fn receive_packet() -> Int32 = "receive_packet"

///|
extern "C" fn wait_packet() -> Unit = "wait_packet"

///|
extern "C" fn deliver_packet(size : Int32) -> Unit = "deliver_packet"

///|
extern "C" fn begin_poll() -> Int32 = "begin_poll"

///|
extern "C" fn announce_listener() -> Unit = "announce_listener"

///|
extern "C" fn now_ms() -> UInt32 = "sys_now"

///|
fn pump_network() -> Unit {
  run_timeouts()
  (after_input.val)()
  (before_events.val)()
  flush_observers()
  (before_receive.val)()
  let n = receive_packet()
  if n == -2 {
    return
  }
  let consumed = (consume_packet.val)(n)
  if n <= 0 {
    wait_packet()
  } else if !consumed {
    deliver_packet(n)
    (after_input.val)()
  }
}

///|
fn poll_network(peers : FixedArray[UInt32]) -> Bool {
  guard begin_poll() == 0 else { return false }
  pump_network()
  poll_peers(peers, peers.length()) == 0
}

///|
/// Only the DNS recovery profile services the link during installation.
let install_pump : Ref[() -> Unit] = Ref(() => ())

///|
pub fn install_turn() -> Unit {
  (install_pump.val)()
}
