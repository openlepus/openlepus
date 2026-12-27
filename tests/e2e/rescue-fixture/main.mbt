///|
priv enum Stall {
  Headers
  Snapshot
  Module
  Upload
  Recovery
}

///|
priv struct Fixture {
  stall : Stall
  assets : Map[String, (String, Bytes)]
  mut events : @socket.Tcp?
  mut requests : Int32
  mut retired : Bool
  mut loads : Int32
  mut posts : Int32
  mut uploaded : Int32
  mut valid_upload : Bool
}

///|
async fn prepare(
  root : String,
  pages : String,
  lang : String,
  stall : Stall,
) -> Fixture {
  let form = if stall is (Upload | Recovery) {
    (
      #|<span id=activity></span><p id=media-note></p><progress id=write-progress hidden></progress>
      #|<form><input id=name required><input type=checkbox id=checkbox><button id=submit>Submit</button></form>
      #|<button id=arm>Arm callbacks</button><button id=release>Release callbacks</button><button id=rebind>Rebind</button><output id=result></output>
      #|<input type=file id=bundle required><button id=install>Upload</button><progress id=upload-progress></progress>
      #|<p id=filename></p><p id=image-info></p><p id=update-result></p><p id=busy></p>
      #|<input id=approval><input type=checkbox id=approve>
    )
  } else if stall is Module {
    (
      #|<span id=activity></span><p id=media-note></p><progress id=write-progress></progress>
      #|<input id=bundle disabled><input id=approval disabled><input id=approve disabled>
      #|<button id=install disabled>Install</button><progress id=upload-progress></progress>
    )
  } else {
    (
      #|<span id=activity role=status></span><p id=media-note></p>
      #|<progress id=write-progress hidden></progress>
      #|<form action=/check method=post><button id=check disabled>Check entire disk</button></form>
    )
  }
  let form = if stall is Recovery {
    form
    .replace(old="id=install", new="id=install disabled")
    .replace(old="id=bundle", new="id=bundle disabled")
  } else {
    form
  }
  let script = if stall is Upload { "bridge" } else { "diagnostics" }
  let entry = if stall is Upload { "web" } else { "diagnostics" }
  let html =
    $|<!doctype html><html lang="\{lang}"><head><link rel=icon href="data:,"><meta name=ui-wasm-main content="/\{entry}.wasm"><meta name=ui-wasm-recovery content="/recovery.wasm"></head>
    $|<body><h1></h1>\{form}<script type=module src=/\{script}.js></script></body></html>
  let assets = { "/": ("text/html", @utf8.encode(html)) }
  async fn load(name : String) -> Bytes {
    let path = if name == "web" {
      "tests/e2e/ffi-client/_build/wasm-gc/release/build/openlepus/ffi-client/ffi-client.wasm"
    } else {
      root + "/" + name + "/" + name + ".wasm"
    }
    let bytes = @fs.read_file(path).binary()
    assets["/" + name + ".wasm"] = ("application/wasm", bytes)
    bytes
  }
  let children = if stall is (Module | Recovery) {
    [load("recovery")]
  } else {
    []
  }
  let ui = @env.get_env_var("OPENLEPUS_UI_ROOT").unwrap_or(
    "tests/e2e/rescue-fixture/.mooncakes/openlepus/ui",
  )
  let js = @build.adapter(
    load(entry),
    children~,
    root=ui,
    shared="/transfer.js",
  )
  assets["/" + script + ".js"] = ("text/javascript", @utf8.encode(js))
  let transfer = @fs.read_file(pages + "/transfer.js")
  assets["/transfer.js"] = ("text/javascript", transfer.binary())
  {
    stall,
    assets,
    events: None,
    requests: 0,
    retired: false,
    loads: 0,
    posts: 0,
    uploaded: 0,
    valid_upload: true,
  }
}

///|
/// Use the HTTP parser for requests. Write directly to the socket so the
/// response can stop before headers, after headers, or inside a Wasm body.
async fn Fixture::serve(self : Fixture, tcp : @socket.Tcp) -> Unit {
  let connection = @http.ServerConnection::new(tcp)
  let request = connection.read_request()
  if self.stall is (Upload | Recovery) &&
    request.path is ("/upload" | "/install") {
    self.posts += 1
    // Read incrementally to make Chromium report intermediate upload progress.
    while connection.read_some(max_len=65536) is Some(bytes) {
      for byte in bytes {
        self.valid_upload = self.valid_upload && byte == b'\x5a'
      }
      self.uploaded += bytes.length()
      @async.sleep(4)
    }
    if self.stall is Recovery {
      self.valid_upload = self.valid_upload &&
        request.headers.get("X-OpenLepus-Confirm") == Some("0123456789abcdef")
      tcp.write(
        "HTTP/1.1 200 OK\r\nContent-Length: 10\r\nConnection: close\r\n\r\ninstalled\n",
      )
    } else {
      tcp.write(
        "HTTP/1.1 200 OK\r\nX-OpenLepus-Code: update_invalid\r\nContent-Length: 8\r\nConnection: close\r\n\r\nreceived",
      )
    }
    return
  }
  if self.stall is Upload && request.path == "/pending" {
    @async.sleep(400)
    tcp.write(
      "HTTP/1.1 200 OK\r\nContent-Length: 4\r\nConnection: close\r\n\r\nlate",
    )
    return
  }
  guard request.meth is Get else {
    self.posts += 1
    tcp.write("HTTP/1.1 405 Method Not Allowed\r\nConnection: close\r\n\r\n")
    return
  }
  if request.path == "/events" {
    self.requests += 1
    let second = self.requests == 2 && !(self.stall is Module)
    self.events = Some(tcp)
    if !second || self.stall is Snapshot {
      tcp.write(
        "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n",
      )
    }
    if !second {
      let state = if self.stall is (Module | Recovery) {
        "blank"
      } else {
        "unverified"
      }
      tcp.write("data: \{state} idle\n\n")
    }
    // Only the browser can retire the second stream.
    defer (if second { self.retired = true })
    ignore(tcp.read_some())
    return
  }
  guard self.assets.get(request.path) is Some((mime, data)) else {
    tcp.write("HTTP/1.1 404 Not Found\r\nConnection: close\r\n\r\n")
    return
  }
  tcp.write(
    "HTTP/1.1 200 OK\r\nContent-Type: \{mime}\r\nContent-Length: \{data.length()}\r\nConnection: close\r\n\r\n",
  )
  if request.path == "/recovery.wasm" {
    self.loads += 1
    if self.loads == 1 && self.stall is Module {
      tcp.write(data[:8].to_owned())
      ignore(tcp.read_some())
      return
    }
  }
  tcp.write(data)
}

///|
/// One line per command and response. Control traffic never reaches Chrome.
async fn Fixture::command(self : Fixture, line : String) -> String {
  match line {
    "posts" => self.posts.to_string()
    "uploaded" => self.uploaded.to_string()
    "valid-upload" => self.valid_upload.to_string()
    "requests" => self.requests.to_string()
    "loads" => self.loads.to_string()
    "retired" => self.retired.to_string()
    "disconnect" => {
      guard self.events is Some(stream) && self.requests == 1 else {
        fail("expected the initial event stream")
      }
      stream.close()
      "ok"
    }
    "checking" | "idle" => {
      guard self.events is Some(stream) && self.stall is (Module | Recovery) else {
        fail("missing transfer stream")
      }
      stream.write("data: blank \{line}\n\n")
      "ok"
    }
    _ => fail("unknown fixture command \{line}")
  }
}

///|
async fn main {
  guard @env.args() is [_, root, pages, lang, mode] && lang is ("en" | "zh-CN") else {
    fail("expected dashboard build directory, language and stall")
  }
  let stall = match mode {
    "headers" => Headers
    "snapshot" => Snapshot
    "module" => Module
    "upload" => Upload
    "recovery" => Recovery
    _ => fail("unknown stall")
  }
  let fixture = prepare(root, pages, lang, stall)
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      server.run_forever(
        (tcp, _) => fixture.serve(tcp),
        max_connections=16,
        allow_failure=true,
      )
    })
    @stdio.stdout.write("http://127.0.0.1:\{server.addr.port()}\n")
    while @stdio.stdin.read_until("\n") is Some(line) {
      let result = fixture.command(line)
      @stdio.stdout.write("\{result}\n")
    }
  })
}
