///|
/// The firmware pump lends both pointers for one DHCP frame or DNS message.
/// Copy the input and finish writing any reply before returning.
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
#borrow(src)
extern "C" fn write_frame(dst : Frame, src : Bytes, n : UInt64) -> Frame = "memcpy"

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
#export_name("dhcp_start")
pub fn dhcp_start(now : UInt64, dns_ready : Int32) -> Int32 {
  guard @dhcp.Store::new(Rescue, 4, guard_second=true) is Some(store) else {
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
#export_name("dhcp_receive")
pub fn dhcp_receive(
  now : UInt64,
  input : Frame,
  size : Int32,
  output : Frame,
) -> Int32 {
  guard size is (282..<=1514) && address_service.val is Some(engine) else {
    return 0
  }
  let data = frame_bytes(input, size)
  // listen_port accepts only this designated virt NIC in the opt-in build.
  guard engine.ethernet(now, b"\x52\x54\x00\x00\x03\x01", data[:])
    is Some(reply) &&
    reply.length() <= 1514 else {
    return 0
  }
  ignore(write_frame(output, reply, reply.length().to_uint64()))
  reply.length()
}

///|
#export_name("dhcp_stop")
pub fn dhcp_stop() -> Unit {
  if address_service.val is Some(engine) {
    engine.stop()
    address_service.val = None
  }
}
