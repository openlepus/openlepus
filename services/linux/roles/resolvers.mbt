///|
/// One frame on the foreground worker's private pipes. The channel identifies
/// the instance. Its generation starts at one and advances even on A → B → A.
/// Two network-order IPv4 slots follow the generation. Zero means absent.
pub const RESOLVER_FRAME = 16

///|
#derive(Eq, Debug)
pub(all) struct Resolvers {
  primary : String?
  alternate : String?
}

///|
pub fn Resolvers::encode(self : Resolvers, generation : UInt64) -> Bytes raise {
  fn slot(ip : String?) -> Bytes raise {
    guard ip is Some(ip) else { return b"\x00\x00\x00\x00" }
    guard @model.ipv4_bytes(ip) is Some(raw) && raw[0] != 0 else {
      fail("invalid resolver")
    }
    raw
  }
  guard generation != 0UL &&
    (
      self.alternate is None ||
      (self.primary is Some(_) && self.primary != self.alternate)
    ) else {
    fail("invalid resolver set")
  }
  generation.to_be_bytes() + slot(self.primary) + slot(self.alternate)
}

///|
pub fn Resolvers::decode(frame : Bytes, expected : UInt64) -> Resolvers raise {
  guard frame.length() == RESOLVER_FRAME else { fail("invalid resolver frame") }
  fn address(i : Int32) -> String? {
    if frame[i:i + 4] == b"\x00\x00\x00\x00" {
      None
    } else {
      Some(
        "\{frame[i].to_int()}.\{frame[i+1].to_int()}.\{frame[i+2].to_int()}.\{frame[i+3].to_int()}",
      )
    }
  }
  let pair : Resolvers = { primary: address(8), alternate: address(12), }
  guard pair.encode(expected) == frame else {
    fail("unexpected resolver generation")
  }
  pair
}

///|
/// The DNS cache generation belongs to a worker, independent of the
/// supervisor's inspection sequence and the controller's request token.
#derive(Eq, Debug)
pub(all) struct ResolverSnapshot {
  generation : UInt64
  pair : Resolvers
}

///|
pub fn ResolverSnapshot::fixed(ip : String) -> ResolverSnapshot {
  { generation: 1UL, pair: { primary: Some(ip), alternate: None, }, }
}

///|
pub fn ResolverSnapshot::frame(self : ResolverSnapshot) -> Bytes raise {
  self.pair.encode(self.generation)
}
