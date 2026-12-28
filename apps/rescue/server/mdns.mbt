///|
extern "C" fn mdns_open() -> Int32 = "mdns_open"

///|
extern "C" fn mdns_close() -> Unit = "mdns_close"

///|
#borrow(info)
extern "C" fn mdns_take(info : FixedArray[Int32]) -> Int32 = "mdns_take"

///|
extern "C" fn mdns_data() -> Frame = "mdns_data"

///|
let mdns_info : FixedArray[Int32] = FixedArray::make(2, 0)

///|
// Destination group or service, on-link source, neither broadcast nor self.
fn mdns_allowed(flags : Int32) -> Bool {
  (flags & 3) != 0 && (flags & 28) == 4
}

///|
#borrow(data)
extern "C" fn mdns_send(data : Bytes, size : Int32, multicast : Bool) -> Unit = "mdns_send"

///|
fn mdns_output(reply : @dns.MdnsReply?) -> Unit {
  match reply {
    Some(Multicast(data)) => mdns_send(data, data.length(), true)
    Some(Unicast(data)) => mdns_send(data, data.length(), false)
    None => ()
  }
}

///|
fn init {
  dns_profile.val = true
  install_pump.val = pump_network
  start_resolver.val = () => {
    let now = milliseconds()
    if @dns.Mdns::new("rescue.local", RESCUE_ADDRESS, now, now.to_uint())
      is Some(host) &&
      mdns_open() == 0 {
      poll_resolver.val = () => mdns_output(host.tick(milliseconds()))
      after_input.val = () => {
        let n = mdns_take(mdns_info)
        let port = mdns_info[0]
        if n >= 12 &&
          port != 0 &&
          mdns_allowed(mdns_info[1]) &&
          !host.conflict() {
          let data = frame_bytes(mdns_data(), n)
          mdns_output(host.receive(data[:], port, milliseconds()))
          if host.conflict() {
            console("mDNS unavailable\r\n\u0000")
          }
        }
      }
      stop_resolver.val = () => {
        mdns_output(host.withdraw())
        mdns_close()
      }
    } else {
      console("mDNS unavailable\r\n\u0000")
    }
    // Never advertise an ordinary DNS server in DHCP option 6.
    0
  }
}
