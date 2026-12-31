///|
/// The controller owns only these two tables. No free-form commands or
/// arbitrary table names cross the adapter.
#derive(Eq, Debug)
pub(all) enum PacketMatch {
  Ingress(String)
  Egress(String)
  IPv4
  Source(@model.IPv4Interface)
  Destination(String)
  EstablishedOrRelated
  Icmp
  Tcp(Int32)
  Udp(Int32)
  UdpSource(Int32)
}

///|
#derive(Eq, Debug)
pub(all) enum Decision {
  Accept
  Drop
  Reject
  Masquerade
}

///|
#derive(Eq, Debug)
pub(all) struct PacketRule {
  matches : Array[PacketMatch]
  decision : Decision
}

///|
#derive(Eq, Debug)
pub(all) enum Policy {
  Router(
    input~ : Array[PacketRule],
    forward~ : Array[PacketRule],
    nat~ : Array[PacketRule],
  )
  Station
}

///|
priv struct Chain {
  name : String
  hook : Int32
  priority : Int32
  accept : Bool
  rules : Array[PacketRule]
}

///|
fn Policy::chains(self : Policy) -> Array[Chain] {
  match self {
    Router(input~, forward~, nat~) =>
      [
        { name: "input", hook: 1, priority: 0, accept: false, rules: input, },
        {
          name: "forward",
          hook: 2,
          priority: 0,
          accept: false,
          rules: forward,
        },
        {
          name: "postrouting",
          hook: 4,
          priority: 100,
          accept: true,
          rules: nat,
        },
      ]
    Station =>
      [
        {
          name: "input",
          hook: 1,
          priority: 0,
          accept: true,
          rules: [
            { matches: [Ingress("wlan0"), IPv4, Tcp(443)], decision: Drop, },
          ],
        },
      ]
  }
}

///|
fn Policy::identity(self : Policy) -> (Byte, String) {
  match self {
    Router(..) => (2, "router")
    Station => (7, "station")
  }
}

///|
/// Linux nf_tables UAPI. Attribute headers are native endian. Integer
/// attributes are big endian. Comparisons use the register's own byte order.
fn attr(raw_kind : Int32, payload : Bytes) -> @wire.Attribute {
  { raw_kind, payload, }
}

///|
fn num(kind : Int32, value : Int32) -> @wire.Attribute {
  attr(kind, @wire.uint_payload(value.reinterpret_as_uint(), endian=Big))
}

///|
fn label(kind : Int32, value : String) -> @wire.Attribute {
  attr(kind, @wire.string_payload(value))
}

///|
fn nest(kind : Int32, fields : Array[@wire.Attribute]) -> @wire.Attribute raise {
  attr(kind, @wire.encode_attributes(fields))
}

///|
fn expression(
  name : String,
  fields : Array[@wire.Attribute],
) -> @wire.Attribute raise {
  nest(1, [label(1, name), nest(2, fields)])
}

///|
/// Use register 1 for each load followed immediately by its comparison.
/// Keep fields in kernel dump order so readback includes the exact operands.
fn PacketRule::expressions(self : PacketRule) -> Bytes raise {
  let list : Array[@wire.Attribute] = []
  fn meta(key : Int32) -> Unit raise {
    list.push(expression("meta", [num(2, key), num(1, 1)]))
  }
  fn compare(value : Bytes, op : Int32) -> Unit raise {
    list.push(
      expression("cmp", [num(1, 1), num(2, op), nest(3, [attr(1, value)])]),
    )
  }
  fn mask(bits : Bytes) -> Unit raise {
    list.push(
      expression("bitwise", [
        num(1, 1),
        num(2, 1),
        num(3, 4),
        num(6, 0),
        nest(4, [attr(1, bits)]),
        nest(5, [num(1, 0)]),
      ]),
    )
  }
  fn load(base : Int32, offset : Int32, length : Int32) -> Unit raise {
    list.push(
      expression("payload", [
        num(1, 1),
        num(2, base),
        num(3, offset),
        num(4, length),
      ]),
    )
  }
  for item in self.matches {
    match item {
      Ingress(name) | Egress(name) => {
        let value = @wire.string_payload(name)
        guard value.length() > 1 &&
          value.length() <= 16 &&
          !name.contains("\u0000") else {
          fail("invalid interface")
        }
        meta(if item is Ingress(_) { 6 } else { 7 })
        compare(value, 0)
      }
      IPv4 => {
        meta(1)
        compare(b"\x08\x00", 0)
      }
      Source(network) => {
        let address = network.bytes()
        guard @model.ipv4_bytes(network.netmask()) is Some(bits) else {
          fail("invalid mask")
        }
        load(1, 12, 4)
        mask(bits)
        compare(
          Bytes::from_array([
            address[0] & bits[0],
            address[1] & bits[1],
            address[2] & bits[2],
            address[3] & bits[3],
          ]),
          0,
        )
      }
      Destination(address) => {
        guard @model.ipv4_bytes(address) is Some(bytes) else {
          fail("invalid destination")
        }
        load(1, 16, 4)
        compare(bytes, 0)
      }
      EstablishedOrRelated => {
        list.push(expression("ct", [num(1, 1), num(2, 0)]))
        mask(@wire.uint_payload(6U))
        compare(@wire.uint_payload(0U), 1)
      }
      Icmp => {
        meta(16)
        compare(b"\x01", 0)
      }
      Tcp(port) | Udp(port) | UdpSource(port) => {
        guard port is (1..<=65535) else { fail("invalid port") }
        meta(16)
        compare(if item is Tcp(_) { b"\x06" } else { b"\x11" }, 0)
        load(2, if item is UdpSource(_) { 0 } else { 2 }, 2)
        compare(Bytes::from_array([(port >> 8).to_byte(), port.to_byte()]), 0)
      }
    }
  }
  match self.decision {
    Accept | Drop => {
      let code = if self.decision is Accept { 1 } else { 0 }
      list.push(
        expression("immediate", [num(1, 0), nest(2, [nest(2, [num(1, code)])])]),
      )
    }
    Reject => list.push(expression("reject", [num(1, 0), attr(2, b"\x03")]))
    Masquerade => list.push(expression("masq", []))
  }
  @wire.encode_attributes(list)
}
