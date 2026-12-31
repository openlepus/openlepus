///|
/// Each transaction owns a fresh socket. Never mix a multicast event or
/// a truncated datagram into a policy snapshot.
priv struct PolicySocket {
  fd : Int32
  mut sequence : UInt32
  buffer : FixedArray[Byte]
  deadline : Int64
}

///|
fn policy_socket() -> PolicySocket raise {
  let deadline = @linux.BootTime.milliseconds() + 1800L
  let fd = open_socket(protocol=12)
  guard fd >= 0 else { fail("netfilter socket unavailable") }
  { fd, sequence: 0U, buffer: FixedArray::make(65536, 0), deadline, }
}

///|
fn PolicySocket::message(
  self : PolicySocket,
  kind : Int32,
  flags : Int32,
  family : Byte,
  fields : Array[@wire.Attribute],
  subsystem~ : Byte = 0,
) -> @wire.Message raise {
  self.sequence += 1U
  {
    header: { kind, flags, sequence: self.sequence, port: 0U, },
    payload: Bytes::from_array([family, 0, 0, subsystem]) +
    @wire.encode_attributes(fields),
  }
}

///|
fn PolicySocket::write(self : PolicySocket, bytes : Bytes) -> Unit raise {
  guard bytes.length() <= 65536 &&
    @linux.BootTime.milliseconds() < self.deadline &&
    send(self.fd, bytes, bytes.length()) == 0 else {
    fail("netfilter send failed")
  }
}

///|
async fn PolicySocket::read(self : PolicySocket) -> Array[@wire.Message] {
  let meta : FixedArray[Int32] = [0, 0]
  for ;; {
    guard @linux.BootTime.milliseconds() < self.deadline else {
      fail("netfilter timeout")
    }
    let n = receive(self.fd, self.buffer, self.buffer.length(), meta)
    if n == -11 {
      @async.sleep(5)
      continue
    }
    guard n > 0 && meta[0] == 1 && meta[1] == 0 else {
      fail("invalid netfilter datagram")
    }
    let replies = @wire.decode(Bytes::from_array(self.buffer[:n]))
    for reply in replies {
      guard reply.header.sequence == self.sequence &&
        (reply.header.flags & 16) == 0 else {
        fail("interrupted netfilter transaction")
      }
    }
    return replies
  }
}

///|
fn fields_of(
  message : @wire.Message,
  family : Byte,
) -> Array[@wire.Attribute] raise {
  guard message.payload is [f, 0, _, _, .. body] && f == family else {
    fail("invalid policy header")
  }
  @wire.decode_attributes(body.to_owned())
}

///|
fn field(fields : Array[@wire.Attribute], key : Int32) -> Bytes raise {
  guard fields.filter(a => a.kind() == key) is [a] else {
    fail("missing or duplicate policy field")
  }
  a.payload
}

///|
async fn PolicySocket::generation(self : PolicySocket) -> Bytes {
  // NFT_MSG_GETGEN returns NFT_MSG_NEWGEN.
  self.write(@wire.encode(self.message(0xa10, 1, 0, [])))
  guard self.read() is [response] && response.header.kind == 0xa0f else {
    fail("netfilter generation unavailable")
  }
  let value = field(fields_of(response, 0), 1)
  guard value.length() == 4 && value != b"\x00\x00\x00\x00" else {
    fail("invalid generation")
  }
  value
}

///|
/// Only a complete, uninterrupted dump can establish absence. Limit
/// unrelated kernel objects as well as the size of each datagram.
async fn PolicySocket::dump(
  self : PolicySocket,
  kind : Int32,
  family : Byte,
  name : String,
) -> Array[Array[@wire.Attribute]] {
  self.write(@wire.encode(self.message(kind + 1, 0x301, family, [])))
  let rows = []
  let mut count = 0
  for ;; {
    let replies = self.read()
    for index, reply in replies {
      if reply.header.kind == 3 {
        guard index + 1 == replies.length() && @wire.i32(reply.payload, 0) == 0 else {
          fail("incomplete policy dump")
        }
        return rows
      }
      count += 1
      guard count <= 512 &&
        reply.header.kind == kind &&
        (reply.header.flags & 2) == 2 else {
        fail("invalid policy dump")
      }
      let fields = fields_of(reply, family)
      if field(fields, 1) == @wire.string_payload(name) {
        rows.push(fields)
      }
    }
  }
}

///|
fn Chain::attributes(
  self : Chain,
  table : String,
) -> Array[@wire.Attribute] raise {
  [
    label(1, table),
    label(3, self.name),
    nest(4, [num(1, self.hook), num(2, self.priority)]),
    num(5, if self.accept { 1 } else { 0 }),
    label(7, if self.hook == 4 { "nat" } else { "filter" }),
  ]
}

///|
/// The batch begin carries a generation precondition. Only acknowledge
/// completion of the entire replacement, never a prefix of it.
pub async fn Policy::install(self : Policy) -> Unit {
  let s = policy_socket()
  defer ignore(@linux.close_fd(s.fd))
  let (family, name) = self.identity()
  let generation = s.generation()
  let batch = Buffer()
  fn append(message : @wire.Message) -> Unit raise {
    batch.write_bytesview(@wire.encode(message))
  }
  // NFNL_MSG_BATCH_BEGIN, DESTROYTABLE, NEWTABLE. No per-command
  // success ACKs. An error with any other sequence fails the whole write.
  append(s.message(16, 1, 0, [attr(1, generation)], subsystem=10))
  let table = [label(1, name)]
  append(s.message(0xa1a, 1, family, table))
  append(s.message(0xa00, 0x401, family, table))
  for chain in self.chains() {
    append(s.message(0xa03, 0x401, family, chain.attributes(name)))
    for rule in chain.rules {
      append(
        s.message(0xa06, 0xc01, family, [
          label(1, name),
          label(2, chain.name),
          attr(4, rule.expressions()),
        ]),
      )
    }
  }
  let end = s.message(17, 5, 0, [], subsystem=10)
  append(end)
  s.write(batch.to_bytes())
  guard s.read() is [ack] &&
    ack.header.kind == 2 &&
    ack.payload.length() >= 20 &&
    @wire.i32(ack.payload, 0) == 0 &&
    ack.payload[4:20] == @wire.encode(end)[:16] else {
    fail("policy batch rejected")
  }
  guard self.installed() else { fail("policy did not take effect") }
}

///|
/// Compare hooks, priority, default verdict and the ordered expression
/// list in each chain. Ignore generated handles and live counters.
pub async fn Policy::installed(self : Policy) -> Bool {
  let s = policy_socket()
  defer ignore(@linux.close_fd(s.fd))
  let (family, name) = self.identity()
  let before = s.generation()
  // GETTABLE, GETCHAIN and GETRULE return the corresponding NEW records.
  let tables = s.dump(0xa00, family, name)
  let chains = s.dump(0xa03, family, name)
  let rules = s.dump(0xa06, family, name)
  guard before == s.generation() else {
    fail("policy changed during observation")
  }
  if tables.is_empty() {
    return false
  }
  guard tables is [table] else { fail("duplicate table in snapshot") }
  let flags = field(table, 2)
  guard flags.length() == 4 else { fail("invalid table flags") }
  guard flags == num(2, 0).payload else { return false }
  let expected = self.chains()
  guard chains.length() == expected.length() else { return false }
  let mut total = 0
  for chain in expected {
    let matches = []
    for row in chains {
      if field(row, 3) == @wire.string_payload(chain.name) {
        matches.push(row)
      }
    }
    if matches.is_empty() {
      return false
    }
    guard matches is [row] else { fail("duplicate chain in snapshot") }
    for a in chain.attributes(name) {
      guard field(row, a.kind()) == a.payload else { return false }
    }
    let mut index = 0
    for rule in rules {
      if field(rule, 2) != @wire.string_payload(chain.name) {
        continue
      }
      guard index < chain.rules.length() &&
        field(rule, 4) == chain.rules[index].expressions() else {
        return false
      }
      index += 1
    }
    guard index == chain.rules.length() else { return false }
    total += index
  }
  total == rules.length()
}
