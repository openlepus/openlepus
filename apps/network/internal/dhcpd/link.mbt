///|
/// Linux x86-64 and little-endian AArch64. Fd and socklen_t are 32 bits,
/// size_t and ssize_t are 64 bits. Each libc call borrows its buffers
/// synchronously and leaves descriptor ownership with the worker.
#borrow(fd, value)
extern "C" fn setsockopt(
  fd : @types.Fd,
  level : Int32,
  option : Int32,
  value : Bytes,
  length : UInt32,
) -> Int32 = "setsockopt"

///|
#borrow(name)
extern "C" fn if_nametoindex(name : Bytes) -> UInt32 = "if_nametoindex"

///|
#borrow(fd, buf)
extern "C" fn recv(
  fd : @types.Fd,
  buf : FixedArray[Byte],
  length : UInt64,
  flags : Int32,
) -> Int64 = "recv"

///|
extern "C" fn socket(domain : Int32, kind : Int32, protocol : Int32) -> Int32 = "socket"

///|
#borrow(data, peer)
extern "C" fn sendto(
  fd : Int32,
  data : Bytes,
  length : UInt64,
  flags : Int32,
  peer : Bytes,
  address_len : UInt32,
) -> Int64 = "sendto"

///|
const SOL_SOCKET = 1

///|
const SO_REUSEADDR = 2

///|
const SO_BINDTODEVICE = 25

///|
const MSG_DONTWAIT = 0x40

///|
const EAGAIN = 11

///|
/// UdpServer binds before exposing the descriptor. Discard packets queued
/// before device selection. Only EAGAIN confirms the queue is empty.
fn drain(fd : @types.Fd, budget~ : Int32 = 256) -> Unit raise {
  let scratch : FixedArray[Byte] = [0]
  for _ in 0..<budget {
    if recv(fd, scratch, 1UL, MSG_DONTWAIT) < 0L {
      @os_error.check_errno("DHCP receive queue") catch {
        @os_error.OsError(_, raw_code=EAGAIN, ..) => return
        err => raise err
      }
      break
    }
  }
  fail("cannot drain LAN socket")
}

///|
fn set_option(fd : @types.Fd, key : Int32, value : Bytes) -> Unit raise {
  let length = value.length().reinterpret_as_uint()
  guard setsockopt(fd, SOL_SOCKET, key, value, length) == 0 else {
    fail("cannot set DHCP socket option")
  }
}

///|
fn lan_link(fd : @types.Fd, dev : String) -> UInt32 raise {
  let name = @utf8.encode(dev + "\u0000")
  set_option(fd, SO_BINDTODEVICE, name)
  set_option(fd, SO_REUSEADDR, b"\x01\x00\x00\x00")
  drain(fd)
  let index = if_nametoindex(name)
  guard index != 0U else { fail("missing LAN interface") }
  index
}

///|
const AF_PACKET = 17

///|
const SOCK_DGRAM = 2

///|
const SOCK_NONBLOCK = 0x800

///|
const SOCK_CLOEXEC = 0x80000

///|
/// Protocol zero keeps this packet socket send-only. Linux supplies L2.
fn output() -> Int32 {
  socket(AF_PACKET, SOCK_DGRAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0)
}

///|
/// Linux sockaddr_ll from <netpacket/packet.h>. Only the EtherType is in
/// network byte order. The last field has space for eight address bytes.
fn ethernet_peer(link : UInt32, mac : Bytes) -> Bytes? {
  guard link > 0U && link <= 0x7fffffffU && mac.length() == 6 else {
    return None
  }
  let peer = @buffer.Buffer(capacity=20)
  peer.write_uint16_le(AF_PACKET.to_uint16())
  peer.write_uint16_be(0x0800) // ETH_P_IP
  peer.write_uint_le(link)
  peer.write_uint16_le(0) // hardware type
  peer.write_byte(0) // packet type
  peer.write_byte(6)
  peer.write_bytesview(mac)
  peer.write_uint16_le(0)
  Some(peer.to_bytes())
}

///|
/// RFC 2131 §4.1 allows unicast to chaddr before the client can answer ARP.
fn deliver(fd : Int32, link : UInt32, mac : Bytes, data : Bytes) -> Bool {
  guard ethernet_peer(link, mac) is Some(peer) else { return false }
  let len = peer.length().reinterpret_as_uint()
  let sent = sendto(
    fd,
    data,
    data.length().to_uint64(),
    MSG_DONTWAIT,
    peer,
    len,
  )
  sent == data.length().to_int64()
}
