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
) -> Frame = "frame_in"

///|
#borrow(data)
extern "C" fn send_frame(data : Bytes, size : Int32) -> Int32 = "dhcp_send"

///|
#borrow(sample)
extern "C" fn sample_ticks(sample : FixedArray[UInt64]) -> Unit = "sample_ticks"

///|
let ticks : FixedArray[UInt64] = FixedArray::make(2, 0UL)

///|
fn seconds() -> UInt64 {
  sample_ticks(ticks)
  ticks[0] / ticks[1]
}

///|
fn milliseconds() -> UInt64 {
  sample_ticks(ticks)
  ticks[0] / (ticks[1] / 1000UL)
}

///|
fn frame_bytes(input : Frame, size : Int32) -> Bytes {
  let scratch = FixedArray::make(size, b'\x00')
  ignore(read_frame(scratch, input, size.to_uint64()))
  Bytes::from_array(scratch[:])
}

///|
let address_service : Ref[@dhcp.Engine?] = Ref(None)

///|
let device = b"\x52\x54\x00\x00\x03\x01"

///|
/// One volatile entry per candidate. No firmware buffers or pointers
/// survive a pump call. The four checks share the existing lease slots.
let checks : Array[@dhcp.Probe] = []

///|
fn dhcp_start(now : UInt64, dns_ready : Int32) -> Int32 {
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
fn dhcp_tick(now : UInt64) -> Unit {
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
      checks.retain(probe => probe.check.current())
      if checks.length() < @dhcp.MAX_CHECKS &&
        check.arp_request(device) is Some(query) &&
        send_frame(query, query.length()) == 0 {
        checks.push(check.sent(device, milliseconds()))
      } else {
        ignore(check.finish(now, Inconclusive))
      }
    }
  }
}

///|
/// Observe the ARP header before lwIP processes the original frame.
/// Respond to one positive observation immediately, even on a busy link.
fn dhcp_arp(now : UInt64, input : Frame) -> Unit {
  guard !checks.is_empty() else { return }
  let frame = frame_bytes(input, 42)
  for i, probe in checks {
    if probe.observe(Arp(frame[:])) is Some(evidence) {
      ignore(checks.remove(i))
      transmit(now, probe.check.finish(now, evidence))
      return
    }
  }
}

///|
/// Only an empty receive queue can complete a silent observation. On
/// errors or persistent load abandon checks without authorizing offers.
fn dhcp_poll(now : UInt64, status : Int32) -> Unit {
  guard !checks.is_empty() else { return }
  let event : @dhcp.ProbeEvent = if status < 0 {
    Failed
  } else if status == 0 {
    Drained(milliseconds())
  } else {
    Busy(milliseconds())
  }
  while checks.get(0) is Some(probe) {
    guard probe.observe(event) is Some(evidence) else { return }
    ignore(checks.remove(0))
    transmit(now, probe.check.finish(now, evidence))
    if !(event is Failed) {
      return
    }
  }
}

///|
fn dhcp_receive(now : UInt64, input : Frame, size : Int32) -> Unit {
  guard size is (282..<=1514) && address_service.val is Some(engine) else {
    return
  }
  let data = frame_bytes(input, size)
  transmit(now, engine.begin_ethernet(now, device, data[:]))
}

///|
fn dhcp_stop() -> Unit {
  checks.clear()
  if address_service.val is Some(engine) {
    engine.stop()
    address_service.val = None
  }
}

///|
extern "C" fn packet_data() -> Frame = "packet_data"

///|
let dns_profile : Ref[Bool] = Ref(false)

///|
/// Ethernet plus the longest IPv4 and UDP headers. The DHCP engine checks
/// the complete datagram after this routing decision.
let packet_header : FixedArray[Byte] = FixedArray::make(82, 0)

///|
fn packet_kind(size : Int32) -> Int32 {
  guard size >= 34 else { return 0 }
  let h = packet_header
  ignore(
    read_frame(
      h,
      packet_data(),
      (if size < 82 { size } else { 82 }).to_uint64(),
    ),
  )
  guard h[12] == 8 else { return 0 }
  if size >= 42 && h[13] == 6 {
    return 1
  }
  guard h[13] == 0 && h[23] == 17 else { return 0 }
  // DNS-enabled firmware shares UDP with lwIP even if DNS failed to bind.
  if !dns_profile.val {
    return 2
  }
  let udp = 14 + (h[14].to_int() & 15) * 4
  if udp >= 34 && udp + 8 <= size && h[udp + 2] == 0 && h[udp + 3] == 67 {
    2
  } else {
    0
  }
}

///|
let start_resolver : Ref[() -> Int32] = Ref(() => 0)

///|
let stop_resolver : Ref[() -> Unit] = Ref(() => ())

///|
let poll_resolver : Ref[() -> Unit] = Ref(() => ())

///|
fn init {
  dedicated.val = true
  let previous = Ref(0UL)
  let now = Ref(0UL)
  start_services.val = () => {
    let ready = (start_resolver.val)()
    if dhcp_start(seconds(), ready) != 0 {
      console("DHCP unavailable\r\n\u0000")
    }
  }
  stop_services.val = () => {
    dhcp_stop()
    (stop_resolver.val)()
  }
  before_receive.val = () => {
    now.val = seconds()
    if now.val != previous.val {
      previous.val = now.val
      dhcp_tick(now.val)
    }
    (poll_resolver.val)()
  }
  consume_packet.val = size => {
    guard size > 0 else {
      dhcp_poll(now.val, size)
      return false
    }
    let kind = packet_kind(size)
    if kind == 1 {
      dhcp_arp(now.val, packet_data())
    }
    dhcp_poll(now.val, 1)
    if kind == 2 {
      dhcp_receive(now.val, packet_data(), size)
    }
    kind == 2
  }
}
