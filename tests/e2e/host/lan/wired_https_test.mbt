///|
/// Each cold boot has its own settings disk. Never retry the first GET
/// against an already running router.
async fn wired_https(
  profile : String,
  run : async (@async.TaskGroup, String, String) -> Unit,
) -> Unit {
  let cold = profile != "native"
  @lab.isolated(timeout=if cold { 30000 } else { 60000 }, (group, dir) => {
    let port = @lab.free_port()
    let debug = @env.get_env_var("OPENLEPUS_TEST_LOG")
    let enabled = cold && debug != Some("off")
    let args = @lab.qemu(
      @lab.wired_image(
        dir,
        services=profile,
        extra?=if enabled { Some(trace_layer(dir)) } else { None },
      ),
      "OPENLEPUS_ROLE=router mac80211_hwsim.radios=0 OPENLEPUS_WAN=eth1 OPENLEPUS_LAN=eth0 OPENLEPUS_SERVICES=" +
      profile,
    )
    let cpus = @lab.router_cpus()
    args.append(["-smp", cpus])
    @lab.link(
      args,
      "wan",
      "11:01",
      "server=on,addr.type=unix,addr.path=" + dir + "/wan",
    )
    args.append([
      "-netdev",
      "user,id=lan,restrict=on,net=10.42.0.0/24,hostfwd=tcp:127.0.0.1:" +
      port +
      "-10.42.0.1:443",
      "-device",
      "virtio-net-device,netdev=lan,mac=52:54:00:00:12:01",
    ])
    @lab.state_disk(args, dir, ro=profile == "split")
    let mode = if enabled {
      @env.get_env_var("OPENLEPUS_HTTPS_CAPTURE").unwrap_or("")
    } else {
      ""
    }
    let capture = @shared.capture(dir, @string.parse_int(port), mode)
    let filter = @shared.capture_filter(capture)
    guard filter != "invalid" else { fail("invalid HTTPS capture mode") }
    if filter != "" {
      args.append(["-object", filter])
    }
    let trace = @shared.new_https(enabled)
    let roles = @shared.new_roles(false)
    let lines = []
    if mode == "both" {
      group.spawn_bg(no_wait=true, () => {
        loopback_trace(group, port, lines) catch {
          _ => ()
        }
      })
    }
    let start = @async.now()
    let router = @lab.console(group, args, on_line=line => {
      @shared.role_line(roles, line)
      @shared.serial(trace, line, (@async.now() - start).to_int())
    })
    defer @async.protect_from_cancel(() => router.machine.stop())
    let mut passed = false
    defer @async.protect_from_cancel(() => {
      let report = !passed || debug == Some("debug")
      if enabled && report {
        println(@shared.native_report(trace, passed))
      }
      if @shared.finish_capture(capture) && report {
        let summary = try {
          let result = @process.run(
            "tcpdump",
            [
              "-tt",
              "-nn",
              "-K",
              "-c",
              "96",
              "-r",
              dir + "/first.pcap",
              "ip and tcp and port 443",
            ],
            stdout=Collect,
            stderr=Collect,
          )
          @shared.tcp_summary(result.stdout_text(), 443)
        } catch {
          _ => "unavailable"
        }
        println("HTTPS TCP lan " + summary)
        if mode == "both" {
          println(
            "HTTPS TCP loopback " +
            (if lines.is_empty() {
              "unavailable"
            } else {
              @shared.tcp_summary(lines.join("\n"), @string.parse_int(port))
            }),
          )
        }
      }
    })
    router.milestones([
      "routing ready wan=eth1 lan=eth0", "OpenLepus Router  manager ready",
    ])
    ignore(@shared.attach(trace, (@async.now() - start).to_int()))
    run(group, dir, port)
    if cold {
      assert_true(@shared.role_report(roles) != "")
    }
    println(profile + " wired HTTPS ms " + (@async.now() - start).to_string())
    passed = true
  })
}

///|
async test "first wired HTTPS GET on alternating cold boots" {
  let count = @string.parse_int(
    @env.get_env_var("OPENLEPUS_HTTPS_BOOTS").unwrap_or("1"),
  )
  assert_true(count >= 1 && count <= 50)
  for i in 0..<count {
    wired_https(if i % 2 == 0 { "dhcp" } else { "split" }, (_, dir, port) => {
      ignore(
        @lab.check_https(dir, port, @lab.artifact("wired/server.crt"), true),
      )
    })
  }
}

///|
struct H2 {
  tls : @lab.Machine
  origin : String
  encoder : @hpack.Encoder
  decoder : @hpack.Decoder
  mut id : Int32
  mut ack : Int32
  mut settings : Bool
  headers : Map[Int32, Map[String, String]]
  data : Map[Int32, @buffer.Buffer]
  ended : Map[Int32, Bool]
  reset : Map[Int32, Int32]
  cancelled : Map[Int32, Bool]
}

///|
async fn H2::send(self : H2, frame : @http2.Frame) -> Unit {
  self.tls.child.stdin.write(frame.encode())
}

///|
async fn H2::poll(self : H2) -> Unit {
  let input = self.tls.child.stdout
  let pre = input.read_exactly(9)
  let h = @http2.FrameHeader::decode(pre)
  guard h.length <= 16384 else { fail("oversize HTTP/2 frame") }
  let frame = @http2.decode(
      @lab.join_bytes([pre, input.read_exactly(h.length)]),
    ).0
  let id = h.stream_id
  match frame {
    Settings(ack=true, ..) => self.ack += 1
    Settings(params~, ..) => {
      self.settings = true
      assert_true(params.contains((3, 16)) && params.contains((6, 16384)))
      self.send(Settings(params=[], ack=true))
    }
    Headers(fragment~, end_stream~, end_headers~, ..) => {
      assert_true(end_headers)
      let fields : Map[String, String] = Map([])
      for field in self.decoder.decode(fragment) {
        let (k, v) = field.ascii()
        fields[k] = v
      }
      self.headers[id] = fields
      if end_stream {
        self.ended[id] = true
      }
    }
    Data(data~, end_stream~, ..) => {
      if data.length() > 0 {
        self.send(WindowUpdate(stream_id=0, increment=data.length()))
        if !self.cancelled.contains(id) {
          self.data[id].write_bytesview(data)
        }
      }
      if end_stream {
        self.ended[id] = true
      }
    }
    RstStream(error_code~, ..) => self.reset[id] = error_code
    WindowUpdate(..) => ()
    Ping(payload~, ack=false) => self.send(Ping(payload~, ack=true))
    _ => fail("unexpected HTTP/2 frame " + frame.code().to_string())
  }
}

///|
async fn H2::update(self : H2, params : Array[(Int32, Int32)]) -> Unit {
  let previous = self.ack
  self.send(Settings(params~, ack=false))
  while self.ack == previous {
    self.poll()
  }
}

///|
async fn H2::open(
  self : H2,
  path : String,
  post~ : Bool = false,
  extra~ : Array[(String, String)] = [],
) -> Int32 {
  self.id += 2
  let id = self.id
  let fields = [
    @header.Header::of(":method", if post { "POST" } else { "GET" }),
    @header.Header::of(":scheme", "https"),
    @header.Header::of(":authority", self.origin[8:].to_owned()),
    @header.Header::of(":path", path),
  ]
  for (key, value) in extra {
    fields.push(@header.Header::of(key, value))
  }
  self.data[id] = @buffer.Buffer()
  self.send(
    Headers(
      stream_id=id,
      fragment=self.encoder.encode(fields),
      end_stream=!post,
      end_headers=true,
      priority=None,
      padding=0,
    ),
  )
  id
}

///|
async fn H2::head(self : H2, id : Int32, status : Int32) -> Map[String, String] {
  while !self.headers.contains(id) {
    guard !self.reset.contains(id) else { fail("stream reset before headers") }
    self.poll()
  }
  let head = self.headers[id]
  assert_eq(head[":status"], status.to_string())
  head
}

///|
async fn H2::finish(self : H2, id : Int32) -> Bytes {
  while !self.ended.contains(id) {
    guard !self.reset.contains(id) else {
      fail("stream reset before END_STREAM")
    }
    self.poll()
  }
  self.data[id].to_bytes()
}

///|
async fn H2::cancel(self : H2, id : Int32) -> Unit {
  self.cancelled[id] = true
  self.send(RstStream(stream_id=id, error_code=8))
}

///|
async fn H2::system(self : H2, id : Int32) -> Unit {
  ignore(self.head(id, 200))
  ignore(@json.parse(@utf8.decode(self.finish(id))))
}

///|
async fn H2::observe(
  self : H2,
  body : Bytes,
  status : Int32,
  foreign~ : Bool = false,
) -> Int32 {
  let id = self.open("/api/v1/events", post=true, extra=[
    ("origin", if foreign { "https://other.invalid" } else { self.origin }),
    ("content-type", "application/json"),
    ("content-length", body.length().to_string()),
  ])
  self.send(Data(stream_id=id, data=body, end_stream=true, padding=0))
  ignore(self.head(id, status))
  id
}

///|
async fn H2::observations(self : H2) -> Unit {
  let choice = b"{\"topics\":[\"network.status\",\"system.uptime\"],\"watch\":\"9\"}"
  ignore(self.observe(choice, 403, foreign=true))
  let unknown = self.observe(b"{\"topics\":[\"unknown\"],\"watch\":\"9\"}", 400)
  assert_eq(self.headers[unknown]["x-openlepus-code"], "invalid_selection")
  let live = self.observe(choice, 200)
  assert_eq(self.headers[live]["content-type"], "text/event-stream")
  assert_eq(self.headers[live]["cache-control"], "no-store")
  let mut history = false
  let mut snapshot = false
  while !history || !snapshot {
    guard !self.ended.contains(live) && self.data[live].length() < 524288 else {
      fail("missing history or snapshot")
    }
    self.poll()
    let text = @utf8.decode_lossy(self.data[live].to_bytes())
    let records = text.split("\n\n").to_array()
    for i in 0..<(records.length() - 1) {
      let row = records[i].strip_prefix("data:").unwrap().trim()
      match @json.parse(row) {
        { "type": "history", "watch": "9", .. } => history = true
        {
          "type": "snapshot",
          "revision": "1",
          "data": { "network.status": _, .. },
          ..
        } => snapshot = true
        _ => ()
      }
    }
  }
  self.system(self.open("/api/v1/system"))
  self.cancel(live)
  self.update([(4, 512)])
  let body = b"{\"topics\":[\"network.status\"]}"
  let stalled = []
  for _ in 0..<10 {
    stalled.push(self.observe(body, 200))
  }
  for id in stalled {
    while self.data[id].length() < 512 {
      self.poll()
    }
    assert_eq(self.data[id].length(), 512)
  }
  ignore(self.observe(body, 503))
  self.system(self.open("/api/v1/system"))
  for id in stalled {
    self.cancel(id)
  }
  self.update([(4, 65535)])
  self.cancel(self.observe(body, 200))
}

///|
async fn H2::exercise(self : H2) -> Unit {
  for
    (path, auth, status) in [
      ("/", false, 200),
      ("/api/v1/system", false, 200),
      ("/", true, 200),
      ("/missing", false, 404),
    ] {
    let id = self.open(
      path,
      extra=if auth { [("authorization", "Basic YmFk")] } else { [] },
    )
    let fields = self.head(id, status)
    assert_eq(fields["cache-control"], "no-store")
    assert_eq(fields["x-frame-options"], "DENY")
    assert_false(fields.contains("www-authenticate"))
    let body = self.finish(id)
    if status == 200 {
      assert_false(body.is_empty())
    }
  }
  self.observations()
  let fields = [
    ("content-length", "2"),
    ("content-type", "application/json"),
    ("origin", self.origin),
  ]
  let id = self.open(
    "/api/v1/config",
    post=true,
    extra=[..fields, ("expect", "100-continue")],
  )
  ignore(self.head(id, 100))
  self.headers.remove(id)
  self.send(Data(stream_id=id, data=b"{}", end_stream=true, padding=0))
  ignore(self.head(id, 400))
  for body in [b"{", b"{}"] {
    let stream = self.open("/api/v1/config", post=true, extra=fields)
    self.send(Data(stream_id=stream, data=body, end_stream=false, padding=0))
    self.send(
      Headers(
        stream_id=stream,
        fragment=self.encoder.encode([@header.Header::of("x-test", "end")]),
        end_headers=true,
        end_stream=true,
        priority=None,
        padding=0,
      ),
    )
    while !self.reset.contains(stream) {
      self.poll()
    }
    assert_eq(self.reset[stream], 1)
    let follow = self.open("/")
    ignore(self.head(follow, 200))
    ignore(self.finish(follow))
  }
  for _ in 0..<8 {
    let slow = self.open("/app.js")
    ignore(self.head(slow, 200))
    let sibling = self.open("/api/v1/system")
    self.cancel(slow)
    self.system(sibling)
  }
}

///|
async fn negotiate(
  group : @async.TaskGroup,
  port : String,
  offer : String,
) -> Unit {
  let address = "127.0.0.1:" + port
  let args = [
    "s_client",
    "-connect",
    address,
    "-verify_return_error",
    "-verify_ip",
    "127.0.0.1",
    "-CAfile",
    @lab.artifact("wired/server.crt"),
  ]
  if offer != "" {
    args.append(["-alpn", offer])
  }
  if offer == "unknown" {
    args.push("-state")
  }
  let handshake = @process.run(
    "openssl",
    args,
    stdin=FromFile("/dev/null"),
    stdout=Collect,
    stderr=Collect,
    accepted_exit_code=_ => true,
  )
  if offer == "unknown" {
    let err = handshake.stderr_text().to_lower()
    // Require a transmitted ClientHello and a handshake failure before any
    // session is established. OpenSSL error strings vary across runners.
    let sent = err.contains("write client hello")
    let established = err.contains("negotiation finished successfully")
    assert_true(
      sent &&
      !established &&
      handshake.exit_code != 0 &&
      !err.contains("certificate verify failed"),
      msg="unknown ALPN: exit=" +
        handshake.exit_code.to_string() +
        " " +
        err[:err.length().min(512)].to_owned(),
    )
    return
  }
  assert_eq(handshake.exit_code, 0)
  let h2 = offer.contains("h2")
  let expected = if offer == "" {
    "No ALPN negotiated"
  } else if h2 {
    "ALPN protocol: h2"
  } else {
    "ALPN protocol: http/1.1"
  }
  assert_true(negotiated(handshake.stdout_binary(), expected), msg=expected)
  args.push("-quiet")
  let tls = @lab.launch(group, "openssl", args, stderr=Collect)
  defer @async.protect_from_cancel(() => tls.stop())
  if !h2 {
    tls.child.stdin.write(
      @utf8.encode(
        "GET / HTTP/1.1\r\nHost: " + address + "\r\nConnection: close\r\n\r\n",
      ),
    )
    assert_true(
      tls.child.stdout.text.read_line().unwrap().has_prefix("HTTP/1.1 200"),
    )
    ignore(tls.child.stdout.read_all())
    return
  }
  let session : H2 = {
    tls,
    origin: "https://" + address,
    encoder: @hpack.Encoder::new(),
    decoder: @hpack.Decoder::new(),
    id: -1,
    ack: 0,
    settings: false,
    headers: {},
    data: {},
    ended: {},
    reset: {},
    cancelled: {},
  }
  tls.child.stdin.write(b"PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n")
  session.update([])
  assert_true(session.settings)
  if offer == "h2" {
    session.exercise()
  } else {
    let id = session.open("/")
    ignore(session.head(id, 200))
    ignore(session.finish(id))
  }
}

///|
async test "negotiate wired HTTPS and isolate HTTP/2 requests" {
  wired_https("native", (group, _, port) => {
    for offer in ["", "http/1.1", "http/1.1,h2", "h2,http/1.1", "h2", "unknown"] {
      println("ALPN " + offer)
      @async.with_timeout(12000, () => negotiate(group, port, offer))
    }
  })
}

///|
/// OpenSSL can append binary application records after the TLS report.
fn negotiated(output : Bytes, expected : String) -> Bool {
  let line = @utf8.encode(expected + "\n")
  output.has_prefix(line) || output.find(b"\n" + line) is Some(_)
}

///|
test "ALPN reports can share stdout with binary HTTP/2 frames" {
  let output = b"Verification: OK\nALPN protocol: h2\n---\n\x00\x00\x06\x04\x00\x00\x00\x00\x00\x00\x04\x00\x00\xff\xff"
  assert_true(negotiated(output, "ALPN protocol: h2"))
  assert_false(negotiated(output, "ALPN protocol: http/1.1"))
  assert_false(negotiated(b"ALPN protocol: h2c\n", "ALPN protocol: h2"))
}
