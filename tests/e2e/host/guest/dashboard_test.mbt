///|
struct Console {
  vm : @lab.Machine
  lines : @aqueue.Queue[String]
  tail : @deque.Deque[String]
  port : Int32
  ram : Int32
  mut pid : String
  mut total : Int32
  mut complete : Bool
}

///|
async fn Console::read(self : Console) -> Unit {
  defer self.lines.close()
  while self.vm.child.stdout.text.read_line() is Some(raw) {
    let line = raw.trim_end().to_owned()
    if line.is_empty() ||
      (
        self.tail.is_empty() &&
        !line.has_prefix("Booting Linux on physical CPU")
      ) {
      continue
    }
    if self.tail.length() == 512 {
      ignore(self.tail.pop_front())
    }
    self.tail.push_back(
      if line.length() > 2048 {
        line[:2048].to_owned()
      } else {
        line
      },
    )
    self.lines.put(line)
  }
}

///|
async fn Console::expect(self : Console, marker : String) -> String {
  let result = @async.with_timeout_opt(30000, () => {
    for ;; {
      let line = self.lines.get() catch {
        @aqueue.QueueAlreadyClosed => fail("guest exited before " + marker)
        e => raise e
      }
      if line.find(marker) is Some(i) {
        break line[i + marker.length():].to_owned()
      }
    }
  })
  guard result is Some(after) else { fail("timed out waiting for " + marker) }
  after
}

///|
async fn Console::send(self : Console, command : String) -> Unit {
  self.vm.child.stdin.write(@utf8.encode(command + "\n"))
}

///|
async fn listeners(port : Int32) -> Array[String] {
  let result = []
  for file in ["/proc/net/tcp", "/proc/net/tcp6"] {
    if file.has_suffix("6") && !@fs.exists(file) {
      continue
    }
    for row in @fs.read_text(file).split("\n") {
      if row.split(" ").filter(s => !s.is_empty()).to_array()
        is [_, endpoint, _, "0A", ..] &&
        endpoint.split(":").to_array() is [addr, hex] &&
        @string.parse_int(hex, radix=16) == port {
        result.push(addr.to_owned())
      }
    }
  }
  result
}

///|
fn Console::url(self : Console) -> String {
  "http://127.0.0.1:\{self.port}/"
}

///|
async fn Console::boot(self : Console) -> Unit {
  ignore(self.expect("Booting Linux on physical CPU"))
  ignore(self.expect("Run /init as init process"))
  let suffix = self.expect("init: ready pid=1")
  assert_true(suffix.is_empty() || suffix.has_prefix(" "))
}

///|
async fn Console::service(self : Console) -> Unit {
  let pid = self.expect("init: started pid=")
  assert_true(!pid.is_empty() && pid.iter().all(c => c is ('0'..<='9')))
  let banner = self.expect("OpenLepus OS")
  assert_true(banner.trim().has_prefix("http://10.0.2.15:\{self.port}/"))
  assert_eq(listeners(self.port), ["0100007F"])
  self.send("status")
  let status = self.expect("init: status hostname=openlepus-virt mem_kb=")
  guard status.split(" pid=").to_array() is [kb, running] else {
    fail("invalid guest status")
  }
  assert_eq(running.split(" ").to_array()[0].to_owned(), pid)
  self.pid = pid
  let total = @string.parse_int(kb) * 1024
  assert_true(total > self.ram * 524288 && total <= self.ram * 1048576)
  self.total = total
  let (header, body) = @async.with_timeout(8000, () => {
    @http.get(self.url() + "api/v1/system", headers={ "Connection": "close" })
  })
  assert_eq(header.code, 200)
  guard body.json()
    is { "hostname": "openlepus-virt", "memory_total_bytes": String(bytes), .. } else {
    fail("invalid guest sample")
  }
  assert_eq(bytes, total.to_string())
}

///|
async fn Console::halt(self : Console, command : String) -> Unit {
  self.send(command)
  let suffix = self.expect("init: reaped pid=\{self.pid} status=143")
  assert_true(suffix.is_empty() || suffix.has_prefix(" "))
  if command != "restart" {
    ignore(self.expect("init: " + command))
  }
}

///|
async fn Console::action(self : Console, path : String) -> String {
  match path {
    "/start" => self.url()
    "/memory" => self.total.to_string()
    "/restart" => {
      self.halt("restart")
      "ok"
    }
    "/replacement" => {
      let previous = self.pid
      self.service()
      assert_true(previous != self.pid)
      "ok"
    }
    "/reboot" => {
      self.halt("reboot")
      self.boot()
      self.service()
      "ok"
    }
    "/poweroff" => {
      self.halt("poweroff")
      assert_eq(self.vm.finish(), 0)
      assert_eq(listeners(self.port), [])
      self.complete = true
      "ok"
    }
    "/stop" => "ok"
    _ => fail("unknown guest command")
  }
}

///|
async fn Console::observe(self : Console, group : @async.TaskGroup) -> Unit {
  guard @env.rand(24) is Some(bytes) else { fail("missing entropy") }
  let token = @hex.encode(bytes)
  let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let lock = @async.Mutex()
  group.spawn_bg(no_wait=true, () => {
    server.run_forever(
      (req, conn) => {
        guard req.meth is Post && req.headers.get("X-Runner") == Some(token) else {
          conn.send_response(403, "Forbidden")
          return
        }
        lock.acquire()
        defer lock.release()
        let result = self.action(req.path)
        conn.send_response(200, "OK")
        conn.write(@utf8.encode(result))
      },
      max_connections=4,
    )
  })
  ignore(
    @process.run(
      "moon",
      [
        "-C", "tests/e2e/browser", "test", "guest", "--target", "js", "--deny-warn",
      ],
      cwd=@lab.root,
      extra_env={
        "OPENLEPUS_CONTROL": "http://127.0.0.1:\{server.local_addr().port}/",
        "OPENLEPUS_TOKEN": token,
        "OPENLEPUS_ROOT": @lab.root,
        "OPENLEPUS_GUEST_RAM": self.ram.to_string(),
      },
      accepted_exit_code=c => c == 0,
    ),
  )
  assert_true(self.complete)
}

///|
async fn exercise(ram : Int32, reservation : @socket.TcpServer) -> Unit {
  let port = reservation.local_addr().port.to_int()
  let dir = @shared.build_path(
    @lab.root,
    @env.get_env_var("OPENLEPUS_BUILD_DIR").unwrap_or(""),
    "kernel/serial",
  )
  @fs.mkdir(dir, recursive=true, allow_existing=true)
  let args = @process.run(
    "moon",
    [
      "run",
      "tools/run.mbtx",
      "--",
      "guest-argv",
      port.to_string(),
      ram.to_string(),
    ],
    cwd=@lab.root,
    stdout=Collect,
    accepted_exit_code=c => c == 0,
  )
  guard @json.parse(args.stdout_text()) is Array(argv) else {
    fail("invalid QEMU arguments")
  }
  let options = []
  for arg in argv {
    guard arg is String(s) else { fail("invalid guest argument") }
    options.push(s)
  }
  reservation.close()
  @async.with_task_group(group => {
    let vm = @lab.launch(group, "qemu-system-aarch64", options)
    let console : Console = {
      vm,
      lines: @aqueue.Queue(kind=Blocking(512)),
      tail: @deque.Deque([]),
      ram,
      port,
      pid: "",
      total: 0,
      complete: false,
    }
    defer @async.protect_from_cancel(() => {
      let log = dir + "/guest-\{ram}.log"
      let output = if console.tail.is_empty() {
        "No guest boot banner received"
      } else {
        console.tail.to_array().join("\n")
      }
      @fs.write_text(log, output + "\n")
      println("Guest serial log: " + log)
    })
    defer @async.protect_from_cancel(() => vm.stop())
    group.spawn_bg(no_wait=true, () => console.read())
    console.boot()
    console.service()
    console.observe(group)
  })
}

///|
async test "ARM64 guest dashboard reflects guest RAM and survives service and guest restarts" {
  @async.with_timeout(240000, () => {
    ignore(
      @process.run(
        "moon",
        ["-C", "tests/e2e/browser", "build", "dashboard/probe", "--deny-warn"],
        cwd=@lab.root,
        accepted_exit_code=c => c == 0,
      ),
    )
    let first = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer first.close()
    let second = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer second.close()
    exercise(256, first)
    exercise(512, second)
  })
}
