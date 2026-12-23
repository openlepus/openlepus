///|
priv enum Stall {
  Headers
  Snapshot
  Module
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
}

///|
async fn prepare(root : String, lang : String, stall : Stall) -> Fixture {
  let form = if stall is Module {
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
  let html =
    $|<!doctype html><html lang="\{lang}"><head><link rel=icon href="data:,"></head>
    $|<body><h1></h1>\{form}<script type=module src=/diagnostics.js></script></body></html>
  let assets = { "/": ("text/html", @utf8.encode(html)) }
  async fn load(script : String, wasm : String) -> Unit {
    let js = @fs.read_file("apps/dashboard/public/\{script}.js")
    let bytes = @fs.read_file("\{root}/\{wasm}/\{wasm}.wasm")
    assets["/\{script}.js"] = ("text/javascript", js.binary())
    assets["/\{wasm}.wasm"] = ("application/wasm", bytes.binary())
  }
  load("diagnostics", "diagnostics")
  if stall is Module {
    load("transfer", "recovery")
  }
  {
    stall,
    assets,
    events: None,
    requests: 0,
    retired: false,
    loads: 0,
    posts: 0,
  }
}

///|
/// Use the HTTP parser for requests. Write directly to the socket so the
/// response can stop before headers, after headers, or inside a Wasm body.
async fn Fixture::serve(self : Fixture, tcp : @socket.Tcp) -> Unit {
  let request = @http.ServerConnection::new(tcp).read_request()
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
      let state = if self.stall is Module { "blank" } else { "unverified" }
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
    if self.loads == 1 {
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
      guard self.events is Some(stream) && self.stall is Module else {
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
  guard @env.args() is [_, root, lang, mode] && lang is ("en" | "zh-CN") else {
    fail("expected dashboard build directory, language and stall")
  }
  let stall = match mode {
    "headers" => Headers
    "snapshot" => Snapshot
    "module" => Module
    _ => fail("unknown stall")
  }
  let fixture = prepare(root, lang, stall)
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      server.run_forever((tcp, _) => fixture.serve(tcp), max_connections=16)
    })
    @stdio.stdout.write("http://127.0.0.1:\{server.addr.port()}\n")
    while @stdio.stdin.read_until("\n") is Some(line) {
      let result = fixture.command(line)
      @stdio.stdout.write("\{result}\n")
    }
  })
}
