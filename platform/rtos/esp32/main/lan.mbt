///|
let pool : @dhcp.Pool = {
  network: {
    server_id: 0xc0000201U,
    router: if profile() == 2 || profile() == 3 {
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
  @dns.Record::new("openlepus.plug", A(0xc0000201U), ttl=30U).unwrap(),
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
let answers : Ref[Int32] = Ref(0)

///|
fn service_stats() -> (Int32, Int32, Int32) {
  let seconds = now().reinterpret_as_uint64() / 1000UL
  let mut count = 0
  if engine.snapshot() is Some(state) {
    for item in state.leases {
      if item.expires_at > seconds {
        count += 1
      }
    }
  }
  (count, answers.val, wan_status())
}

///|
#borrow(body)
extern "C" fn store_leases(body : Bytes, size : Int32) -> Int32 = "store_leases"

///|
/// Only bound, unexpired leases are visible. Never publish client IDs.
/// Four rows with at most 63 hostname octets each fit the HTTP slot.
fn lease_page() -> Int32 {
  let seconds = now().reinterpret_as_uint64() / 1000UL
  guard engine.snapshot() is Some(state) else { return 503 }
  let out = @buffer.Buffer(capacity=1024)
  fn decimal(n : UInt32) {
    if n >= 10U {
      decimal(n / 10U)
    }
    out.write_byte((48U + n % 10U).to_byte())
  }
  fn hex(b : Byte) {
    let digits = b"0123456789abcdef"
    out.write_byte(digits[b.to_int() >> 4])
    out.write_byte(digits[b.to_int() & 15])
  }
  fn address_text(ip : UInt32) {
    for i in 0..<4 {
      if i > 0 {
        out.write_byte(b'.')
      }
      decimal((ip >> (24 - 8 * i)) & 255U)
    }
  }
  out.write_bytesview(b"{\"first\":\"")
  address_text(pool.first)
  out.write_bytesview(b"\",\"last\":\"")
  address_text(pool.last)
  out.write_bytesview(b"\",\"mask\":\"")
  address_text(pool.network.mask)
  out.write_bytesview(b"\",\"gateway\":\"")
  address_text(pool.network.router)
  out.write_bytesview(b"\",\"dns\":\"")
  address_text(pool.network.dns)
  out.write_bytesview(b"\",\"lease_s\":")
  decimal(pool.lease_seconds)
  out.write_bytesview(b",\"rows\":[")
  let mut first = true
  for item in state.leases {
    if item.expires_at <= seconds {
      continue
    }
    if !first {
      out.write_byte(b',')
    }
    first = false
    out.write_bytesview(b"{\"ip\":\"")
    address_text(item.address)
    out.write_bytesview(b"\",\"mac\":\"")
    for i in 0..<6 {
      if i > 0 {
        out.write_byte(b':')
      }
      hex(item.chaddr[i])
    }
    out.write_bytesview(b"\",\"left_s\":")
    decimal((item.expires_at - seconds).to_uint())
    out.write_bytesview(b",\"name_hex\":\"")
    if item.hostname is Some(name) && name.length() <= 63 {
      for b in name {
        hex(b)
      }
    }
    out.write_bytesview(b"\"}")
  }
  out.write_bytesview(b"]}")
  let body = out.to_bytes()
  store_leases(body, body.length())
}
