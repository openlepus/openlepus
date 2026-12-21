///|
extern "C" fn fixture_guard() -> Int32 = "openlepus_dhcp_fixture_guard"

///|
extern "C" fn fixture_link_up() -> Int32 = "openlepus_dhcp_fixture_link_up"

///|
extern "C" fn fixture_address() -> Int32 = "openlepus_dhcp_fixture_address"

///|
extern "C" fn fixture_jump() -> Int32 = "openlepus_dhcp_fixture_jump"

///|
fn now() -> UInt64 raise {
  @linux.BootTime.milliseconds().reinterpret_as_uint64()
}

///|
async fn main {
  guard fixture_guard() == 0 &&
    @fs.read_text("/proc/cmdline")
    .trim()
    .split(" ")
    .any(token => token == "OPENLEPUS_DHCP_FIXTURE=1") &&
    fixture_link_up() == 0 else {
    fail("dedicated DHCP guest required")
  }
  let mac = b"\x52\x54\x00\x12\x34\x56"
  let rebind = @fs.read_text("/proc/cmdline")
    .trim()
    .split(" ")
    .any(token => token == "OPENLEPUS_DHCP_REBIND=1")
  let machine = @dhcp.ClientMachine::start(mac, 0x12345678U, now()).unwrap()
  let transport = @dhcpclient.Transport::open("eth0", "eth1", mac)
  defer transport.close()
  guard machine.outbound() is ClientSend(xid, phase, server) else {
    fail("missing discover")
  }
  transport.send(xid, phase, server)
  assert_true(machine.sent(now()))
  let mut selected = false
  let mut applied = false
  let mut rebound = false
  let mut renewed = false
  for _ in 0..<(if rebind { 1200 } else { 500 }) {
    if applied {
      let next = if rebound { 0x87654322U } else { 0x87654321U }
      if machine.tick(now(), next) is ClientSend(xid, phase, server) {
        transport.send(xid, phase, server)
        assert_true(machine.sent(now()))
      }
    }
    if transport.receive() is Some(reply) {
      match machine.receive(reply, now()) {
        ClientSend(xid, phase, server) => {
          guard !selected else { fail("duplicate selection") }
          selected = true
          transport.send(xid, phase, server)
          assert_true(machine.sent(now()))
        }
        ClientApply(grant) => {
          guard selected &&
            grant.address != 0U &&
            grant.reply.lease_seconds is Some(_) else {
            fail("invalid offered lease")
          }
          ignore(machine.applied(true, now()))
          if applied {
            guard rebind && grant.reply.server_id == 0xc0000209U else {
              fail("unexpected rebinding server")
            }
            if rebound {
              renewed = true
              break
            }
            println("DHCP CLIENT: REBOUND")
            rebound = true
            continue
          }
          applied = true
          if !rebind {
            break
          }
          guard fixture_address() == 0 else { fail("fixture address") }
          let wall = @linux.Realtime.milliseconds()
          guard fixture_jump() == 0 &&
            @linux.Realtime.milliseconds() >= wall + 3600000L &&
            !grant.deadlines.expired(now()) else {
            fail("wall clock jump changed the lease")
          }
          println("DHCP CLIENT: WALL JUMP")
        }
        _ => ()
      }
    }
    @async.sleep(10)
  }
  guard applied else { fail("WAN DHCP exchange timed out") }
  guard !rebind || rebound else { fail("WAN DHCP rebinding timed out") }
  guard !rebind || renewed else { fail("replacement server renewal timed out") }
  println("DHCP CLIENT: PASS")
  for ;; {
    @async.sleep(60000)
  }
}
