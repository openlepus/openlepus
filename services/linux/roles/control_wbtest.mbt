///|
#borrow(pair)
extern "C" fn socket_pair(
  domain : Int32,
  kind : Int32,
  protocol : Int32,
  pair : FixedArray[Int32],
) -> Int32 = "socketpair"

///|
extern "C" fn control_peer_is(fd : Int32, uid : Int32) -> Bool = "lepus_control_peer_is"

///|
extern "C" fn effective_uid() -> Int32 = "geteuid"

///|
fn test_control_pair() -> (ControlPeer, ControlPeer) raise {
  let pair : FixedArray[Int32] = [-1, -1]
  // Linux AF_UNIX, SOCK_SEQPACKET | SOCK_NONBLOCK | SOCK_CLOEXEC.
  guard socket_pair(1, 5 | 0x800 | 0x80000, 0, pair) == 0 else {
    fail("control socketpair unavailable")
  }
  ({ fd: pair[0], }, { fd: pair[1], })
}

///|
test "control peers use kernel credentials and reject unprivileged open" {
  let (reader, writer) = test_control_pair()
  defer reader.close()
  defer writer.close()
  let uid = effective_uid()
  assert_true(control_peer_is(reader.fd, uid))
  assert_true(control_peer_is(writer.fd, uid))
  assert_false(control_peer_is(reader.fd, -1))
  if uid == 0 {
    assert_eq(reader.root_process_id(), Some(@linux.process_id()))
  } else {
    assert_true(reader.root_process_id() is None)
  }
  let invalid : FixedArray[Int32] = [-1, -1]
  assert_false(control_listen(invalid, -1))
  assert_false(control_listen(invalid, 2))
  assert_true(control_connect(-1) < 0)
  assert_true(control_connect(2) < 0)
  if uid != 0 {
    assert_false(control_peer_is(reader.fd, 0))
    assert_true(ControlListener::open() is None)
    assert_true(ControlPeer::connect() is None)
    assert_true(ControlListener::open_for(SupervisorControl) is None)
    assert_true(ControlPeer::connect_for(SupervisorControl) is None)
  }
}

///|
/// Verify separate owners cannot steal each other's listener or messages.
async test "isolated network and supervisor control endpoints are independent" {
  if effective_uid() != 0 ||
    @env.get_env_var("OPENLEPUS_CONTROL_ISOLATED") != Some("1") {
    return
  }
  guard ControlListener::open_for(NetworkControl) is Some(network) &&
    ControlListener::open_for(SupervisorControl) is Some(supervisor) else {
    fail("independent control listeners unavailable")
  }
  defer network.close()
  defer supervisor.close()
  assert_true(ControlListener::open_for(NetworkControl) is None)
  assert_true(ControlListener::open_for(SupervisorControl) is None)
  guard ControlPeer::connect_for(NetworkControl) is Some(nclient) &&
    ControlPeer::connect_for(SupervisorControl) is Some(sclient) else {
    fail("independent control clients unavailable")
  }
  defer nclient.close()
  defer sclient.close()
  guard network.accept() is Some(nserver) &&
    supervisor.accept() is Some(sserver) else {
    fail("independent control peers rejected")
  }
  defer nserver.close()
  defer sserver.close()
  assert_true(nclient.send(b"network"))
  assert_true(sclient.send(b"supervisor"))
  assert_eq(nserver.receive(), ControlPacket(b"network"))
  assert_eq(sserver.receive(), ControlPacket(b"supervisor"))
  assert_eq(nserver.receive(), ControlIdle)
  assert_eq(sserver.receive(), ControlIdle)
  supervisor.close()
  assert_true(ControlPeer::connect_for(SupervisorControl) is None)
  assert_true(nclient.send(b"still network"))
  assert_eq(nserver.receive(), ControlPacket(b"still network"))
}

///|
test "control frames are bounded, atomic and nonblocking" {
  let (reader, writer) = test_control_pair()
  defer reader.close()
  defer writer.close()
  assert_eq(reader.receive(), ControlIdle)
  assert_false(writer.send(b""))
  assert_true(writer.send(b"first"))
  assert_true(writer.send(b"second"))
  assert_eq(reader.receive(), ControlPacket(b"first"))
  assert_eq(reader.receive(), ControlPacket(b"second"))
  let maximum = Bytes::from_array(Array::make(512, b'x'))
  let oversized = Bytes::from_array(Array::make(513, b'x'))
  assert_true(writer.send(maximum))
  assert_eq(reader.receive(), ControlPacket(maximum))
  assert_false(writer.send(oversized))
  // A malicious peer can bypass the API but cannot submit a valid prefix.
  assert_eq(control_write(writer.fd, oversized, 513UL), 513L)
  assert_eq(reader.receive(), ControlInvalid)
  assert_eq(reader.receive(), ControlIdle)
  writer.close()
  assert_true(writer.root_process_id() is None)
  assert_eq(reader.receive(), ControlClosed)
}

///|
/// Run only with /run mounted as a disposable tmpfs inside a private user
/// and mount namespace. Never exercise this socket against the host /run.
async test "isolated root control listener authenticates and recovers its pathname" {
  if effective_uid() != 0 ||
    @env.get_env_var("OPENLEPUS_CONTROL_ISOLATED") != Some("1") {
    return
  }
  guard ControlListener::open() is Some(listener) else {
    fail("root control listener unavailable")
  }
  defer listener.close()
  assert_true(ControlListener::open() is None)
  guard ControlPeer::connect() is Some(client) else {
    fail("root control connection unavailable")
  }
  defer client.close()
  guard listener.accept() is Some(server) else {
    fail("root control peer rejected")
  }
  defer server.close()
  assert_eq(server.root_process_id(), Some(@linux.process_id()))
  assert_eq(client.root_process_id(), Some(@linux.process_id()))
  assert_true(client.send(b"request"))
  assert_eq(server.receive(), ControlPacket(b"request"))
  assert_true(server.send(b"result"))
  assert_eq(client.receive(), ControlPacket(b"result"))
  listener.close()
  guard ControlListener::open() is Some(replacement) else {
    fail("stale socket was not replaced")
  }
  replacement.close()
  let path = "/run/lepus-network-control.sock"
  @fs.remove(path)
  @fs.write_text(path, "not a socket")
  assert_true(ControlListener::open() is None)
  assert_eq(@fs.read_text(path), "not a socket")
  @fs.remove(path)
}
