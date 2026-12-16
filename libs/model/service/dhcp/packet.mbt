///|
#derive(Eq, Debug)
pub(all) enum MessageType {
  Discover
  Request
  Decline
  Release
  Inform
}

///|
#derive(Eq, Debug)
pub(all) enum ReplyType {
  Offer
  Ack
  Nak
}

///|
/// A client message from the local Ethernet segment. Addresses use network
/// byte order. The client identifier is opaque, including its type byte.
#derive(Eq, Debug)
pub(all) struct Request {
  kind : MessageType
  xid : UInt32
  broadcast : Bool
  ciaddr : UInt32
  chaddr : Bytes
  client_id : Bytes?
  requested : UInt32?
  server_id : UInt32?
  lease_seconds : UInt32?
  parameters : Bytes?
  hostname : Bytes?
}

///|
/// Set router or dns to zero when the service is unavailable on this link.
#derive(Eq, Debug)
pub(all) struct Network {
  server_id : UInt32
  mask : UInt32
  router : UInt32
  dns : UInt32
}

///|
/// UDP payload and destination on the receiving interface. A client that
/// has yet to bind its address can receive unicast frames at its MAC.
#derive(Eq, Debug)
pub(all) struct Datagram {
  address : UInt32
  port : Int32
  mac : Bytes
  payload : Bytes
}
