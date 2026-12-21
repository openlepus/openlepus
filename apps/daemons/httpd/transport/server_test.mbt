///|
fn identity() -> (String, String) raise {
  let key : @x509.PrivateKey = Ec(@ecdsa.PrivateKey::new(Bytes::make(32, 1)))
  let cert = @x509.self_signed(
    key~,
    cn="router.test",
    serial=b"1",
    not_before=1700000000L,
    not_after=1800000000L,
    exts={ ..@x509.Exts::empty(), san: [Dns("router.test")], },
  )
  (@x509.pem_wrap(cert), key.pkcs8_pem())
}

///|
test "a mismatched device key fails before accepting clients" {
  let (cert, _) = identity()
  let other : @x509.PrivateKey = Ec(@ecdsa.PrivateKey::new(Bytes::make(32, 2)))
  let key = other.pkcs8_pem()
  try @transport.Server::new(cert, key) catch {
    _ => ()
  } noraise {
    _ => fail("accepted another device's key")
  }
}

///|
async test "a cleartext connection never reaches the HTTP handler" {
  let (cert, key) = identity()
  let server = @transport.Server::new(cert, key)
  @async.with_timeout(2000, () => {
    let listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer listener.close()
    let peer = @socket.Tcp::connect(listener.local_addr())
    defer peer.close()
    let conn = listener.accept()
    defer conn.close()
    peer.write(b"GET / HTTP/1.1\r\nHost: router.test\r\n\r\n")
    let mut called = false
    try server.serve(conn, trace=false, _ => called = true) catch {
      _ => assert_false(called)
    } noraise {
      _ => fail("accepted cleartext")
    }
  })
}

///|
async test "TLS 1.2 and 1.3 carry full duplex traffic and close cleanly" {
  let (cert, key) = identity()
  let server = @transport.Server::new(cert, key)
  let response = Bytes::make(32769, b'x')
  let listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer listener.close()
  for version in [@tls.Tls12, Tls13] {
    for
      (offer, expected) in [
        ([], None),
        (["http/1.1"], Some("http/1.1")),
        (["http/1.1", "h2"], Some("h2")),
        (["h2", "http/1.1"], Some("h2")),
        (["h2"], Some("h2")),
      ] {
      @async.with_timeout(10000, () => {
        @async.with_task_group(group => {
          group.spawn_bg(() => {
            let conn = listener.accept()
            defer conn.close()
            server.serve(conn, trace=false, stream => {
              assert_eq(stream.h2(), expected == Some("h2"))
              @async.with_task_group(tasks => {
                tasks.spawn_bg(() => assert_eq(stream.read(), Some(b"hello")))
                stream.write(response)
              })
            })
          })
          let config = @tls.Client::new(
            @x509.Roots::pem(cert),
            policy=@x509.Policy::new(anchor_leaf=true),
            versions=[version],
            alpn=offer,
          )
          let client = @tls.Conn::client(
            config,
            "router.test",
            rand=n => @env.rand(n).unwrap(),
            now=1750000000L,
          )
          let socket = @socket.Tcp::connect(listener.local_addr())
          defer socket.close()
          socket.write(client.take())
          let mut sent = false
          while !client.is_closed() {
            guard socket.read() is Some(input) else {
              fail("missing close_notify")
            }
            client.receive(input)
            if client.is_connected() && !sent {
              assert_eq(client.alpn(), expected)
              assert_true(client.version() == Some(version))
              if version is Tls13 {
                client.update()
              }
              client.write(b"hello")
              sent = true
            }
            if !client.is_closed() {
              socket.write(client.take())
            }
          }
          assert_true(sent)
          assert_true(client.read() == response)
        })
      })
    }
  }
}
