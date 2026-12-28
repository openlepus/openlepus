///|
using @dhcp_worker {lan, table_changed, serve, observation, reply_once}

///|
#borrow(dst)
extern "C" fn boot_id(dst : FixedArray[Byte]) -> Int32 = "boot_id"

///|
extern "C" fn millis() -> Int64 = "millis"

///|
fn seconds() -> UInt64 raise {
  let ms = millis()
  guard ms >= 0 else { fail("clock") }
  (ms / 1000L).reinterpret_as_uint64()
}

///|
extern "C" fn open_link() -> Int32 = "open_link"

///|
extern "C" fn close_link(fd : Int32) -> Int32 = "close"

///|
#borrow(frame)
extern "C" fn send_frame(fd : Int32, frame : Bytes, n : Int32) -> Int64 = "inject"

///|
fn inject(fd : Int32, frame : Bytes) -> Bool {
  send_frame(fd, frame, frame.length()) == frame.length().to_int64()
}

///|
#borrow(dst)
extern "C" fn drain(fd : Int32, dst : FixedArray[Byte]) -> Int32 = "drain"

///|
#borrow(path, data)
extern "C" fn save(path : Bytes, data : Bytes) -> Int32 = "save"

///|
#borrow(path, dst)
extern "C" fn load(path : Bytes, dst : FixedArray[Byte]) -> Int32 = "load_archive"

///|
let mac = b"\x52\x54\x00\x12\x34\x56"

///|
fn ethernet_peer(_link : UInt32, dst : Bytes) -> Bytes? {
  Some(dst + mac + b"\x08\x00")
}

///|
async fn observe(check : @dhcp.AddressCheck) -> @dhcp.Evidence {
  let fd = open_link()
  guard fd >= 0 else { return Inconclusive }
  defer ignore(close_link(fd))
  guard check.arp_request(mac) is Some(query) && inject(fd, query) else {
    return Inconclusive
  }
  let probe = check.sent(mac, millis().reinterpret_as_uint64())
  let buf = FixedArray::make(42, b'\x00')
  @async.sleep(@dhcp.CHECK_MS + 5)
  for _ in 0..<32 {
    match drain(fd, buf) {
      0 =>
        return probe
          .observe(Drained(millis().reinterpret_as_uint64()))
          .unwrap_or(Inconclusive)
      42 =>
        if probe.observe(Arp(Bytes::from_array(buf[:])[:])) is Some(e) {
          return e
        }
      _ => return Inconclusive
    }
  }
  Inconclusive
}

///|
#borrow(dst)
extern "C" fn random_id(dst : FixedArray[Byte], size : UInt64) -> Unit = "arc4random_buf"

///|
async fn main {
  let network = subnet()
  let path = @utf8.encode("/run/leases-\{network}\u0000")
  let ip = 0x0a000001U + (network.reinterpret_as_uint() << 16)
  let pool : @dhcp.Pool = {
    network: { server_id: ip, mask: 0xffffff00U, router: ip, dns: ip, },
    first: ip + 99U,
    last: ip + 149U,
    lease_seconds: 120U,
  }
  let id = FixedArray::make(16, b'\x00')
  random_id(id, 16UL)
  id[6] = (id[6] & 15) | 64
  id[8] = (id[8] & 63) | 128
  guard boot_id(id) == 0 else { fail("boot id") }
  let boot = Bytes::from_array(id[:])
  let data = FixedArray::make(65536, b'\x00')
  let n = match load(path, data) {
    -2 => 0 // ENOENT
    size if size > 0 && size < data.length() => size
    _ => fail("load")
  }
  let store = if n == 0 {
    lan.store()
  } else {
    lan.decode_archive(Bytes::from_array(data[:n]), boot, seconds()).0
  }
  let engine = @dhcp.Engine::start(store, pool, seconds()).unwrap()
  let socket = @socket.UdpServer(@socket.Addr::parse("0.0.0.0:67"))
  let fd = open_link()
  guard fd >= 0 else { fail("bpf") }
  println(
    "\{lan.service} ready \{lan.leases} from \{lan.archive}, restored bytes=\{n} leases=\{engine.snapshot().unwrap().leases.length()}",
  )
  let counts = observation()
  serve(
    engine,
    clock=seconds,
    counts~,
    probe=observe,
    receive=() => {
      match @async.with_timeout_opt(1000, () => socket.recv(max_len=1473)) {
        Some((data, peer)) if peer.port == 68 => Datagram(@dhcp.parse(data))
        Some(_) => Datagram(None)
        None => Idle
      }
    },
    checkpoint=(prev, next, now) => {
      if table_changed(prev, next) {
        let ok = save(path, lan.encode_archive(next, boot, now)) == 0
        println("checkpoint=\{ok} leases=\{next.leases.length()}")
        ok
      } else {
        true
      }
    },
    send=p => {
      let result = reply_once(
        p,
        mac => ethernet_peer(1U, mac),
        seconds,
        @async.is_being_cancelled,
        (peer, packet) => inject(fd, peer + packet),
      )
      counts.record(result)
      guard result is Sent else { fail("output") }
      println("DHCP sent")
    },
  )
}
