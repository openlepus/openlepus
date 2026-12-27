///|
async test "independent fresh volumes retain their identity across restarts" {
  let a = @fs.tmpdir(prefix="openlepus-id")
  defer @fs.remove(a, recursive=true)
  let b = @fs.tmpdir(prefix="openlepus-id")
  defer @fs.remove(b, recursive=true)
  for root in [a, b] {
    @fs.write_binary(root + "/identity", fresh)
  }
  let first = load_local(a)
  let other = load_local(b)
  assert_true(first.id != other.id)
  assert_true(first.fingerprint != other.fingerprint)
  assert_true(first.private_key != other.private_key)
  assert_eq(first.addresses.length(), 8)
  for address in first.addresses {
    assert_false(other.addresses.contains(address))
    assert_eq(address[0] & b'\x03', b'\x02')
  }
  let again = load_local(a)
  assert_eq(first.id, again.id)
  assert_eq(first.addresses, again.addresses)
  assert_eq(first.fingerprint, again.fingerprint)
  assert_true(first.certificate == again.certificate)
  assert_true(first.private_key == again.private_key)
  let leaf = @x509.parse(@x509.pems(first.certificate)[0])
  assert_true(leaf.matches("10.42.0.1"))
  assert_true(leaf.valid_at(1800000000L))
}

///|
async test "a staging file cannot supersede the published record" {
  let root = @fs.tmpdir(prefix="openlepus-id")
  defer @fs.remove(root, recursive=true)
  let path = root + "/identity"
  @fs.write_binary(path, fresh)
  @fs.write_binary(path + ".tmp", b"partial")
  let id = load_local(root)
  assert_false(@fs.exists(path + ".tmp"))
  let competing = generate(@system.source)
  @fs.write_binary(path + ".tmp", competing)
  assert_eq(load_local(root).id, id.id)
  @fs.rename(path + ".tmp", path, replace=true)
  assert_eq(load_local(root).id, decode(competing).id)
}

///|
async test "missing or damaged records never authorize a new identity" {
  let root = @fs.tmpdir(prefix="openlepus-id")
  defer @fs.remove(root, recursive=true)
  let path = root + "/identity"
  assert_true((Some(load_local(root)) catch { _ => None }) is None)
  assert_false(@fs.exists(path))
  let record = generate(@system.source)
  let damaged = Bytes::makei(record.length(), i => {
    if i == 24 {
      record[i] ^ b'\x01'
    } else {
      record[i]
    }
  })
  for
    bytes in [
      b"",
      b"OpenLepus TF fresh",
      record[:135].to_owned(),
      damaged,
      Bytes::make(200, 0),
    ] {
    @fs.write_binary(path, bytes)
    assert_true((Some(load_local(root)) catch { _ => None }) is None)
    assert_true(@fs.read_binary(path) == bytes)
  }
  @fs.remove(path)
  @fs.write_binary(root + "/other", fresh)
  @fs.symlink(target=root + "/other", path)
  assert_true((Some(load_local(root)) catch { _ => None }) is None)
  assert_true(@fs.read_binary(root + "/other") == fresh)
}

///|
test "entropy failure cannot produce a fallback identity" {
  assert_true(
    (Some(generate(@moonseed.Replay::new(b""))) catch { _ => None }) is None,
  )
}

///|
async test "runtime publication is atomic and refuses a different live identity" {
  let root = @fs.tmpdir(prefix="openlepus-runtime")
  defer @fs.remove(root, recursive=true)
  let first = decode(generate(@system.source))
  @fs.mkdir(root + "/device.tmp")
  @fs.write_text(root + "/device.tmp/server.key", "interrupted")
  first.publish(root)
  first.publish(root)
  let other = decode(generate(@system.source))
  assert_true((Some(other.publish(root)) catch { _ => None }) is None)
  assert_true(@fs.read_text(root + "/device/server.key") == first.private_key)
  assert_eq(@fs.read_text(root + "/device/id"), first.id)
}

///|
test "router identity binds the local name and keeps the legacy certificate separate" {
  let record = generate(@system.source)
  let old = decode(record)
  let named = decode(record, mdns=true)
  let leaf = @x509.parse(@x509.pems(named.certificate)[0])
  assert_true(leaf.matches("10.42.0.1"))
  assert_true(leaf.matches("router.local"))
  assert_false(leaf.matches("rescue.local"))
  assert_eq(named.fingerprint, decode(record, mdns=true).fingerprint)
  assert_eq(named.id, old.id)
  assert_false(
    @x509.parse(@x509.pems(old.certificate)[0]).matches("router.local"),
  )
}
