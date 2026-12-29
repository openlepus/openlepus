///|
/// The private scalar never enters the model, journal or dashboard.
pub struct Identity {
  id : String
  addresses : Array[Bytes]
  certificate : String
  fingerprint : String
  priv private_key : String
}

///|
let fresh = b"OpenLepus TF fresh v1\n"

///|
let magic = b"OL-TFID1"

///|
/// For a board without verified factory addresses only. A single private
/// record covers the device ID, P-256 scalar and eight local addresses.
fn[S : @moonseed.Source] generate(source : S) -> Bytes raise {
  let body = Buffer()
  body.write_bytesview(magic)
  body.write_bytesview(@moonseed.bytes(16, source))
  body.write_bytesview(@ecdsa.PrivateKey::generate(source).bytes())
  let random = @moonseed.bytes(48, source)
  for i in 0..<8 {
    let start = i * 6
    body.write_byte((random[start] & b'\xfc') | b'\x02')
    body.write_bytesview(random[start + 1:start + 6])
  }
  body.write_bytesview(@sha2.hash(body.to_bytes(), kind=Sha256))
  body.to_bytes()
}

///|
fn decode(record : Bytes, mdns~ : Bool = false) -> Identity raise {
  guard record.length() == 136 &&
    record[:8] == magic[:] &&
    record[104:] == @sha2.hash(record[:104], kind=Sha256)[:] else {
    fail("invalid TF identity record")
  }
  let addresses : Array[Bytes] = []
  for i in 0..<8 {
    let start = 56 + i * 6
    let address = record[start:start + 6].to_owned()
    guard (address[0] & b'\x03') == b'\x02' && !addresses.contains(address) else {
      fail("invalid TF address set")
    }
    addresses.push(address)
  }
  let serial = record[8:24].to_owned()
  guard serial != Bytes::make(16, 0) else { fail("empty TF identifier") }
  let id = @hex.encode(serial)
  let key : @x509.PrivateKey = Ec(@ecdsa.PrivateKey::new(record[24:56]))
  // A fresh router has no trusted wall clock. Use fixed dates and a
  // deterministic signature so a restart preserves the certificate pin.
  let der = @x509.self_signed(
    key~,
    cn="OpenLepus Wired \{id}",
    serial~,
    not_before=1577836800L,
    not_after=2208988800L,
    exts={
      ..@x509.Exts::empty(),
      san: if mdns {
        [Ip(b"\x0a\x2a\x00\x01"), Dns("router.local")]
      } else {
        [Ip(b"\x0a\x2a\x00\x01")]
      },
    },
  )
  {
    id,
    addresses,
    certificate: @x509.pem_wrap(der),
    fingerprint: @hex.encode(@sha2.hash(der, kind=Sha256)),
    private_key: key.pkcs8_pem(),
  }
}

///|
async fn read_record(path : String) -> Bytes {
  guard @fs.kind(path, follow_symlink=false) is Regular else {
    fail("regular TF identity required")
  }
  let file = @fs.open(path, mode=ReadOnly)
  defer file.close()
  let size = file.size()
  guard size == 136L || size == fresh.length().to_int64() else {
    fail("invalid TF identity size")
  }
  file.read_exactly(size.to_int())
}

///|
/// Called by the single network owner after validating and mounting p8.
/// Only the explicit factory marker permits generation. A missing or
/// damaged record is never interpreted as an uninitialized device.
pub async fn load_local(root : String, mdns~ : Bool = false) -> Identity {
  let path = root + "/identity"
  let directory = @fs.open(root, mode=ReadOnly)
  defer directory.close()
  let bytes = read_record(path)
  if bytes == fresh {
    let tmp = path + ".tmp"
    @fs.remove(tmp, allow_missing=true)
    let candidate = generate(@system.source)
    ignore(decode(candidate, mdns~))
    @fs.write_binary(
      tmp,
      candidate,
      permission=0o600,
      create_mode=CreateNew,
      sync=Full,
    )
    @fs.rename(tmp, path, replace=true)
    directory.sync()
    guard read_record(path) == candidate else {
      fail("TF identity readback failed")
    }
    decode(candidate, mdns~)
  } else {
    let identity = decode(bytes, mdns~)
    // A previous owner might have stopped after rename and before sync.
    directory.sync()
    identity
  }
}

///|
/// Publish the whole runtime directory in one rename. A restarted
/// controller must agree with credentials already served this boot.
pub async fn Identity::publish(self : Identity, root : String) -> Unit {
  let dest = root + "/device"
  let tmp = dest + ".tmp"
  let files = [
    ("/id", self.id),
    ("/server.crt", self.certificate),
    ("/server.key", self.private_key),
  ]
  if @fs.exists(dest) {
    guard @fs.kind(dest, follow_symlink=false) is Directory else {
      fail("invalid runtime identity")
    }
    for (name, value) in files {
      guard @fs.kind(dest + name, follow_symlink=false) is Regular &&
        @fs.read_text(dest + name) == value else {
        fail("runtime identity mismatch")
      }
    }
    return
  }
  @fs.remove(tmp, recursive=true, allow_missing=true)
  @fs.mkdir(tmp, permission=0o700)
  for (name, value) in files {
    @fs.write_text(tmp + name, value, permission=0o600, create_mode=CreateNew)
  }
  @fs.rename(tmp, dest, replace=false)
}

///|
/// The network owner calls this only on a new Live tmpfs before publication.
pub async fn seed_live(root : String) -> Unit {
  @fs.write_binary(
    root + "/identity",
    fresh,
    permission=0o600,
    create_mode=CreateNew,
  )
}
