///|
fn radio_pool() -> @dhcp.Pool raise {
  let args = [
    "lepus-dhcpd", "--pid-file=/run/wlan-dhcp.pid", "wlan0", "10.43.0.1", "255.255.255.0",
    "10.43.0.20", "10.43.0.80",
  ]
  assert_true(
    (Some(config(args, uplink=Some("wan"))) catch { _ => None }) is None,
  )
  let (owner, dev, pool) = config(args)
  assert_true(owner.scope == Radio)
  assert_eq(dev, "wlan0")
  assert_eq(pool.last - pool.first + 1U, radio.capacity.reinterpret_as_uint())
  pool
}

///|
test "the switch listener requires its board uplink" {
  let input = [
    "lepus-dhcpd", "--pid-file=/run/dhcp.pid", "lan0", "10.42.0.1", "255.255.255.0",
    "10.42.0.100", "10.42.0.150",
  ]
  let (owner, dev, _) = config(input, uplink=Some("wan"))
  assert_true(owner.scope == Lan && dev == "lan0")
  for uplink in [None, Some("eth1"), Some("lan0")] {
    assert_true((Some(config(input, uplink~)) catch { _ => None }) is None)
  }
}

///|
test "the extra virt NIC requires the installed policy" {
  let input = [
    "lepus-dhcpd", "--pid-file=/run/dhcp.pid", "eth2", "10.42.0.1", "255.255.255.0",
    "10.42.0.100", "10.42.0.150",
  ]
  assert_true(
    (Some(config(input, uplink=Some("eth1"))) catch { _ => None }) is None,
  )
  assert_true(
    (Some(config(input, uplink=Some("eth1"), virt=true)) catch { _ => None })
    is Some(_),
  )
  assert_true(
    (Some(config(input, uplink=Some("eth2"), virt=true)) catch { _ => None })
    is None,
  )
}

///|
test "the simulated radio accepts only its own device, PID and pool" {
  for
    (pid, dev, first) in [
      ("dhcp", "wlan0", "10.43.0.20"),
      ("wlan-dhcp", "eth0", "10.43.0.20"),
      ("wlan-dhcp", "wlan1", "10.43.0.20"),
      ("wlan-dhcp", "wlan0", "10.42.0.20"),
    ] {
    let input = [
      "lepus-dhcpd",
      "--pid-file=/run/\{pid}.pid",
      dev,
      "10.43.0.1",
      "255.255.255.0",
      first,
      "10.43.0.80",
    ]
    assert_true((Some(config(input)) catch { _ => None }) is None)
  }
}

///|
test "a station with no request list receives the local gateway, DNS and timers" {
  let pool = radio_pool()
  let server = @dhcp.Engine::start(radio.store(), pool, 10UL).unwrap()
  defer server.stop()
  let client = { ..discover(), parameters: None, lease_seconds: None, }
  let offer = server.receive(10UL, client).unwrap()
  assert_eq(offer.yiaddr, pool.first)
  let packet = @dhcp.encode(pool.network, client, offer)
  let options = b"\x35\x01\x02\x36\x04\x0a\x2b\x00\x01" +
    b"\x33\x04\x00\x00\x0e\x10\x01\x04\xff\xff\xff\x00" +
    b"\x03\x04\x0a\x2b\x00\x01\x06\x04\x0a\x2b\x00\x01" +
    b"\x3a\x04\x00\x00\x07\x08\x3b\x04\x00\x00\x0c\x4e\xff"
  assert_true(packet.payload[240:].has_prefix(options[:]))
}

///|
test "exhausting every simulated radio address leaves the wired pool available" {
  let pool = radio_pool()
  let wireless = @dhcp.Engine::start(radio.store(), pool, 10UL).unwrap()
  defer wireless.stop()
  let wired = @dhcp.Engine::start(lan.store(), test_pool(), 10UL).unwrap()
  defer wired.stop()
  for i in 0..<radio.capacity {
    let peer = {
      ..discover(),
      client_id: Some(Bytes::from_array([1, i.to_byte()])),
    }
    let address = wireless.receive(10UL, peer).unwrap().yiaddr
    assert_eq(address, pool.first + i.reinterpret_as_uint())
    let grant = {
      ..peer,
      kind: Request,
      server_id: Some(pool.network.server_id),
      requested: Some(address),
    }
    assert_eq(wireless.receive(10UL, grant).unwrap().kind, Ack)
  }
  assert_eq(wireless.receive(11UL, discover()), None)
  assert_eq(wireless.snapshot().unwrap().counts.available, 0)
  assert_eq(wired.receive(11UL, discover()).unwrap().yiaddr, test_pool().first)
}

///|
async test "identical clients on two networks survive separate restarts and expire independently" {
  let root = @fs.tmpdir(prefix="dhcp-scopes")
  defer @fs.remove(root, recursive=true)
  let wired = test_volume(root)
  let wireless = { ..wired, owner: radio, }
  let peer = { ..discover(), client_id: Some(b"\xff\x01\x00\x02"), }
  for
    (volume, pool, name, duration) in [
      (wired, test_pool(), b"wired", 60U),
      (wireless, radio_pool(), b"wireless", 8U),
    ] {
    let server = restart(volume, pool, 10UL)
    defer server.stop()
    Recovery::Ready(server).publish(volume.owner, root, 10UL)
    let before = server.snapshot().unwrap()
    let request = {
      ..peer,
      hostname: Some(name),
      lease_seconds: Some(duration),
    }
    let offer = server.receive(10UL, request).unwrap()
    let ack = server
      .receive(10UL, {
        ..request,
        kind: Request,
        requested: Some(offer.yiaddr),
        server_id: Some(pool.network.server_id),
      })
      .unwrap()
    assert_eq(ack.kind, Ack)
    assert_eq(ack.yiaddr, pool.first)
    assert_true(
      volume.checkpoint(root, before, server.snapshot().unwrap(), 10UL),
    )
  }
  let leases = @fs.read_text(root + "/leases")
  assert_true(leases.contains("10.42.0.100 wired"))
  assert_true(
    @fs.read_text(root + "/wlan.leases").contains("10.43.0.20 wireless"),
  )
  let client = restart(wired, test_pool(), 11UL)
  defer client.stop()
  let station = restart(wireless, radio_pool(), 11UL)
  let bound = station.snapshot().unwrap()
  let active = client.snapshot().unwrap()
  assert_eq(active.leases[0].client_id, peer.client_id)
  assert_eq(bound.leases[0].client_id, peer.client_id)
  assert_false(wired.checkpoint(root, active, bound, 11UL))
  station.stop()
  let read_only = { ..wireless, writable: false, }
  let recovered = read_only.recover(radio_pool(), 12UL)
  guard recovered is ReadOnly(observer) else { fail("missing radio lease") }
  defer observer.stop()
  recovered.publish(radio, root, 12UL)
  assert_eq(observe_expiry(radio, observer, root, 19UL), None)
  ignore(client.tick(19UL))
  assert_eq(client.snapshot().unwrap().leases, active.leases)
  assert_eq(@fs.read_text(root + "/wlan.leases"), "#pool 0 0 0 0 61 61\n")
  assert_eq(@fs.read_text(root + "/wlan-dhcp.storage"), "readonly\n")
  assert_eq(@fs.read_text(root + "/dhcp.storage"), "ready\n")
  assert_eq(@fs.read_text(root + "/leases"), leases)
}

///|
async test "a valid archive copied between scopes fails closed only on its destination" {
  let root = @fs.tmpdir(prefix="dhcp-swap")
  defer @fs.remove(root, recursive=true)
  let wired = test_volume(root)
  let wireless = { ..wired, owner: radio, }
  restart(wired, test_pool(), 100UL).stop()
  restart(wireless, radio_pool(), 100UL).stop()
  let path = root + "/dhcp-radio.v1"
  let contents = @fs.read_binary(path)
  let original = @fs.read_binary(root + "/" + ARCHIVE)
  @fs.write_binary(path, original)
  assert_true(wireless.recover(radio_pool(), 101UL) is Invalid)
  restart(wired, test_pool(), 101UL).stop()
  @fs.remove(path)
  assert_true(wireless.recover(radio_pool(), 101UL) is Invalid)
  @fs.write_binary(path, contents)
  @fs.write_binary(root + "/" + ARCHIVE, contents)
  assert_true(wired.recover(test_pool(), 101UL) is Invalid)
  restart(wireless, radio_pool(), 101UL).stop()
}
