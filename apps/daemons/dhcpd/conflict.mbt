///|
const SOCK_RAW = 3

///|
const ETH_P_ARP : UInt16 = 0x0806

///|
#borrow(peer)
extern "C" fn bind_packet(fd : Int32, peer : Bytes, len : UInt32) -> Int32 = "bind"

///|
#borrow(address, len)
extern "C" fn packet_name(
  fd : Int32,
  address : FixedArray[Byte],
  len : FixedArray[UInt32],
) -> Int32 = "getsockname"

///|
#borrow(data)
extern "C" fn recv_packet(
  fd : Int32,
  data : FixedArray[Byte],
  length : UInt64,
  flags : Int32,
) -> Int64 = "recv"

///|
/// sockaddr_ll on the bound Ethernet device. The hardware type and
/// interface index are native endian. Only the protocol is big endian.
fn device_mac(name : FixedArray[Byte], size : UInt32, peer : Bytes) -> Bytes? {
  guard size is (18U..<=20U) &&
    name.length() >= 18 &&
    Bytes::from_array(name[:8])[:] == peer[:8] &&
    name[8] == 1 &&
    name[9] == 0 &&
    name[11] == 6 else {
    return None
  }
  Some(Bytes::from_array(name[12:18]))
}

///|
/// A fresh protocol-zero packet socket starts with no queued frames.
/// Enable only ARP on the worker's LAN index. Consume at most 32 frames,
/// even on a busy link. A full budget cannot establish silence.
async fn observe(link : UInt32, check : @dhcp.AddressCheck) -> @dhcp.Evidence {
  guard @ethernet.peer(link, b"\xff\xff\xff\xff\xff\xff", protocol=ETH_P_ARP)
    is Some(peer) else {
    return Inconclusive
  }
  let fd = socket(AF_PACKET, SOCK_RAW | SOCK_NONBLOCK | SOCK_CLOEXEC, 0)
  guard fd >= 0 else { return Inconclusive }
  defer ignore(@linux.close_fd(fd))
  let name = FixedArray::make(20, b'\x00')
  let size : FixedArray[UInt32] = [20U]
  guard bind_packet(fd, peer, 20U) == 0 &&
    packet_name(fd, name, size) == 0 &&
    device_mac(name, size[0], peer) is Some(mac) &&
    check.arp_request(mac) is Some(query) &&
    @ethernet.deliver(fd, peer, query) else {
    return Inconclusive
  }
  let probe = check.sent(
    mac,
    @linux.BootTime.milliseconds().reinterpret_as_uint64(),
  )
  // Only the Ethernet and ARP headers are needed, regardless of padding.
  let scratch = FixedArray::make(42, b'\x00')
  let mut budget = 32
  for delay in [5, @dhcp.CHECK_MS - 5] {
    @async.sleep(delay)
    for ;; {
      let n = recv_packet(fd, scratch, 42UL, MSG_DONTWAIT)
      if n < 0L {
        @os_error.check_errno("LAN ARP receive") catch {
          @os_error.OsError(_, raw_code=EAGAIN, ..) => break
          _ => return Inconclusive
        }
        return Inconclusive
      }
      if n == 42L &&
        probe.observe(Arp(Bytes::from_array(scratch[:])[:])) is Some(evidence) {
        return evidence
      }
      budget -= 1
      if budget == 0 {
        return Inconclusive
      }
    }
    let now = @linux.BootTime.milliseconds().reinterpret_as_uint64()
    if probe.observe(Drained(now)) is Some(evidence) {
      return evidence
    }
  }
  // Early wakeups must not shorten the observation window.
  Inconclusive
}
