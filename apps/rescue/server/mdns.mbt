///|
extern "C" fn mdns_open() -> Int32 = "mdns_open"

///|
extern "C" fn mdns_close() -> Unit = "mdns_close"

///|
extern "C" fn mdns_take() -> Int32 = "mdns_take"

///|
extern "C" fn mdns_data() -> Frame = "mdns_data"

///|
extern "C" fn mdns_port() -> Int32 = "mdns_port"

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
        let n = mdns_take()
        if n > 0 && !host.conflict() {
          let data = frame_bytes(mdns_data(), n)
          mdns_output(host.receive(data[:], mdns_port(), milliseconds()))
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
