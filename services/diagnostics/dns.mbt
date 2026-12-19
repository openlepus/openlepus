///|
/// DNS names are rendered label by label; control and non-ASCII bytes from
/// an untrusted response never become terminal control sequences.
fn dns_name(wire : Bytes) -> String {
  let parts : Array[String] = []
  let mut index = 0
  while index < wire.length() && wire[index] != 0 {
    let size = wire[index].to_int()
    index += 1
    let label = String::from_iter(
      wire[index:index + size]
      .iter()
      .map(b => {
        if b >= 33 && b <= 126 && b != 46 && b != 92 {
          b.to_int().to_char().unwrap()
        } else {
          '?'
        }
      }),
    )
    parts.push(label)
    index += size
  }
  if parts.is_empty() {
    "."
  } else {
    parts.join(".")
  }
}

///|
async fn nslookup(name : String, selected : String?) -> Unit {
  let resolver = match selected {
    Some(address) => address
    None => {
      guard @router.snapshot() is Some(reading) &&
        reading.state.controller == Some(Current) else {
        fail("local DNS address unavailable; specify a resolver")
      }
      reading.state.settings.lan
    }
  }
  nslookup_at(name, resolver, resolver + ":53")
}

///|
async fn nslookup_at(name : String, resolver : String, target : String) -> Unit {
  println("Resolver: \{resolver}")
  for ipv6 in [false, true] {
    match @dnslookup.lookup(target, name, ipv6~) {
      Timeout => raise NoReply(resolver)
      Answer(rcode~, records~) => {
        guard rcode == 0 else { fail("DNS response code \{rcode}") }
        for record in records {
          let owner = dns_name(record.owner)
          match record.value {
            Address4(bytes) =>
              println(
                "\{owner} A \{bytes[0].to_int()}.\{bytes[1].to_int()}.\{bytes[2].to_int()}.\{bytes[3].to_int()}",
              )
            Address6(bytes) =>
              println("\{owner} AAAA \{@socket.IpAddr::v6(bytes)}")
            Alias(wire) => println("\{owner} CNAME \{dns_name(wire)}")
          }
        }
      }
    }
  }
}
