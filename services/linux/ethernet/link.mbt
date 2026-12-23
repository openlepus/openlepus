///|
const AF_PACKET = 17

///|
const MSG_DONTWAIT = 0x40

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
/// Linux sockaddr_ll from <netpacket/packet.h>. Only the EtherType is in
/// network byte order. The last field has space for eight address bytes.
pub fn peer(link : UInt32, mac : Bytes, protocol~ : UInt16 = 0x0800) -> Bytes? {
  guard mac.length() == 6 else { return None }
  address(link, protocol, mac)
}

///|
pub fn ipv4_bind(link : UInt32) -> Bytes? {
  address(link, 0x0800, b"")
}

///|
fn address(link : UInt32, protocol : UInt16, mac : Bytes) -> Bytes? {
  guard link > 0U && link <= 0x7fffffffU else { return None }
  let peer = @buffer.Buffer(capacity=20)
  peer.write_uint16_le(AF_PACKET.to_uint16())
  peer.write_uint16_be(protocol)
  peer.write_uint_le(link)
  peer.write_uint16_le(0) // hardware type
  peer.write_byte(0) // packet type
  peer.write_byte(mac.length().to_byte())
  peer.write_bytesview(mac)
  for i = mac.length(); i < 8; i = i + 1 {
    peer.write_byte(0)
  }
  Some(peer.to_bytes())
}

///|
/// Send one complete datagram without waiting for ARP or blocking the caller.
pub fn deliver(fd : Int32, peer : Bytes, data : Bytes) -> Bool {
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
