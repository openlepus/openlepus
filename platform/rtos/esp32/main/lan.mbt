///|
let pool : @dhcp.Pool = {
  network: {
    server_id: 0xc0000201U,
    router: if profile() == 2 {
      0xc0000201U
    } else {
      0U
    },
    dns: 0xc0000201U,
    mask: 0xffffff00U,
  },
  first: 0xc0000264U,
  last: 0xc0000267U,
  lease_seconds: 60U,
}

///|
let engine : @dhcp.Engine = @dhcp.Engine::start(
  @dhcp.Store::new(Lan, 4).unwrap(),
  pool,
  0UL,
).unwrap()

///|
let records : Array[@dns.Record] = [
  @dns.Record::new("plug.test", A(0xc0000201U), ttl=30U).unwrap(),
]

///|
fn lease(src : UInt32, body : BytesView, seconds : UInt64) -> @dhcp.Outbound? {
  guard @dhcp.parse(body) is Some(req) &&
    req.ciaddr == src &&
    engine.prepare(seconds, req) is Some(pending) else {
    return None
  }
  pending.encode(seconds)
}

///|
fn resolve(src : UInt32, body : BytesView) -> Bytes? {
  guard src >= pool.first && src <= pool.last else { return None }
  @dns.local_reply(body, records[:], tcp=false)
}
