///|
/// The firmware pump lends its input for one DHCP frame or DNS message.
/// Copy the input before returning.
#external
pub type Frame

///|
#borrow(dst)
extern "C" fn read_frame(
  dst : FixedArray[Byte],
  src : Frame,
  n : UInt64,
) -> Frame = "memcpy"

///|
#borrow(data)
extern "C" fn send_frame(data : Bytes, size : Int32) -> Int32 = "dhcp_send"

///|
extern "C" fn milliseconds() -> UInt64 = "dhcp_millis"

///|
fn frame_bytes(input : Frame, size : Int32) -> Bytes {
  let scratch = FixedArray::make(size, b'\x00')
  ignore(read_frame(scratch, input, size.to_uint64()))
  Bytes::from_array(scratch[:])
}

///|
const RESCUE_ADDRESS : UInt32 = 0x0a00020fU

///|
let address_service : Ref[@dhcp.Engine?] = Ref(None)

///|
let device = b"\x52\x54\x00\x00\x03\x01"

///|
/// One volatile entry per candidate. No firmware buffers or pointers
/// survive a pump call. The four checks share the existing lease slots.
let checks : Array[(@dhcp.AddressCheck, UInt64)] = []

///|
#export_name("dhcp_start")
pub fn dhcp_start(now : UInt64, dns_ready : Int32) -> Int32 {
  guard address_service.val is None &&
    @dhcp.Store::new(Rescue, 4, guard_second=true) is Some(store) else {
    return -1
  }
  let pool : @dhcp.Pool = {
    network: {
      server_id: RESCUE_ADDRESS,
      mask: 0xffffff00U,
      router: 0U,
      dns: if dns_ready == 1 {
        RESCUE_ADDRESS
      } else {
        0U
      },
    },
    first: 0x0a000220U,
    last: 0x0a000223U,
    lease_seconds: 60U,
  }
  guard @dhcp.Engine::start(store, pool, now) is Some(engine) else { return -1 }
  address_service.val = Some(engine)
  0
}

///|
#export_name("dhcp_tick")
pub fn dhcp_tick(now : UInt64) -> Unit {
  if address_service.val is Some(engine) {
    ignore(engine.tick(now))
  }
}

///|
/// Copy at most one frame into the existing SNP transmit buffer. Start
/// observing only after SNP returned that buffer successfully.
fn transmit(now : UInt64, action : @dhcp.Action) -> Unit {
  match action {
    Done(None) => ()
    Done(Some(pending)) =>
      if pending.ethernet(now, device) is Some(data) {
        ignore(send_frame(data, data.length()))
      }
    Check(check) => {
      checks.retain(entry => entry.0.current())
      if checks.length() < 4 &&
        check.arp_request(device) is Some(query) &&
        send_frame(query, query.length()) == 0 {
        checks.push((check, milliseconds() + @dhcp.CHECK_MS.to_uint64()))
      } else {
        ignore(check.finish(now, Inconclusive))
      }
    }
  }
}

///|
/// Observe the ARP header before lwIP processes the original frame.
/// Respond to one positive observation immediately, even on a busy link.
#export_name("dhcp_arp")
pub fn dhcp_arp(now : UInt64, input : Frame) -> Unit {
  guard !checks.is_empty() else { return }
  let frame = frame_bytes(input, 42)
  for i, (check, _) in checks {
    if check.matches(device, frame[:]) {
      ignore(checks.remove(i))
      transmit(now, check.finish(now, Occupied))
      return
    }
  }
}

///|
/// Only an empty receive queue can complete a silent observation. On
/// errors or persistent load abandon checks without authorizing offers.
#export_name("dhcp_poll")
pub fn dhcp_poll(now : UInt64, status : Int32) -> Unit {
  guard checks.get(0) is Some((check, deadline)) else { return }
  if status < 0 {
    for (pending, _) in checks {
      ignore(pending.finish(now, Inconclusive))
    }
    checks.clear()
  } else if milliseconds() >= deadline {
    ignore(checks.remove(0))
    let evidence : @dhcp.Evidence = if status == 0 { Silent } else { Inconclusive }
    transmit(now, check.finish(now, evidence))
  }
}

///|
#export_name("dhcp_receive")
pub fn dhcp_receive(
  now : UInt64,
  input : Frame,
  size : Int32,
) -> Unit {
  guard size is (282..<=1514) && address_service.val is Some(engine) else {
    return
  }
  let data = frame_bytes(input, size)
  transmit(now, engine.begin_ethernet(now, device, data[:]))
}

///|
#export_name("dhcp_stop")
pub fn dhcp_stop() -> Unit {
  checks.clear()
  if address_service.val is Some(engine) {
    engine.stop()
    address_service.val = None
  }
}
