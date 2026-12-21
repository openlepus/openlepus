///|
/// Linux HTTPS entry point. The LAN can start before the clock is set.
/// Authentication uses the device's credentials, without client certificates,
/// tickets or replayable early data.
struct Server {
  config : @tls.Server
}

///|
/// Parse the provisioned PEM files and check that the leaf owns the key
/// before advertising readiness. Keep HTTP/1.1 for older clients and WSS.
pub fn Server::new(certificate : String, key : String) -> Server raise {
  let config = @tls.Server::new(
    @x509.pems(certificate),
    @x509.PrivateKey::pem(key),
    versions=[Tls13, Tls12],
    alpn=["h2", "http/1.1"],
    groups=[@ext.x25519, @ext.secp256r1],
    strict=true,
  )
  { config, }
}

///|
/// Run one connection. The caller owns the socket and closes it after
/// this task completes or is cancelled.
pub async fn Server::serve(
  self : Server,
  socket : @socket.Tcp,
  trace~ : Bool,
  handle : async (Stream) -> Unit,
) -> Unit {
  // The TLS random callback cannot raise. Seed once per connection so an
  // unavailable OS entropy source rejects only this connection. Each
  // handshake is bounded well below HMAC-DRBG's reseed interval.
  guard @env.rand(48) is Some(seed) else { fail("TLS entropy unavailable") }
  let rng = @drbg.HmacDrbg::new(
    () => @sha2.Hasher::new(kind=Sha256),
    entropy=seed[:32],
    nonce=seed[32:],
    personalization=b"OpenLepus HTTPS",
  )
  defer rng.wipe()
  let tls = @tls.Conn::server(self.config, rand=n => try! rng.generate(n))
  let stream : Stream = { socket, tls, trace, lock: @async.Mutex(), }
  @async.with_timeout(10000, () => {
    let mut remaining = CONTROL_LIMIT
    while !tls.is_connected() {
      guard !tls.is_closed() else { fail("TLS closed during handshake") }
      remaining = stream.receive(remaining)
    }
  })
  handle(stream)
  tls.close()
  stream.flush()
}
