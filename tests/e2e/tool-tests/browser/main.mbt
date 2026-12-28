///|
/// One suite owns a serial control channel. Children belong to the suite's
/// task group, including when the test driver exits before sending close.
struct Supervisor {
  group : @async.TaskGroup
  root : String
  suite : String
  mut child : @process.Process?
  mut port : Int32
}

///|
async fn line(child : @process.Process) -> String {
  guard child.stdout.text.read_until("\n") is Some(reply) else {
    fail("service exited before replying")
  }
  reply
}

///|
async fn Supervisor::stop(self : Supervisor) -> Unit {
  guard self.child is Some(child) else { return }
  self.child = None
  defer child.stdout.close()
  if self.suite == "rescue-subscription" {
    child.stdin.close()
    if @async.with_timeout_opt(2000, () => child.wait()) is Some(code) {
      guard code == 0 else { fail("fixture exited with status \{code}") }
      return
    }
  }
  child.cancel()
  ignore(child.wait())
  guard self.suite == "dashboard" else { fail("fixture did not stop on EOF") }
}

///|
fn announced_port(line : String, requested : Int32) -> Int32 raise {
  guard line.split("http://127.0.0.1:").to_array() is [_, tail] &&
    tail.split("/").to_array() is [number, _] else {
    fail("Manager did not announce a loopback URL")
  }
  let port = @string.parse_int(number, radix=10)
  guard port > 0 && port <= 65535 && (requested == 0 || requested == port) else {
    fail("Manager did not bind the requested port")
  }
  port
}

///|
async fn Supervisor::manager(self : Supervisor, port : Int32) -> String {
  self.stop()
  let child = @process.spawn(
    self.group,
    self.root + "/llvm/debug/build/openlepus/manager/manager.exe",
    [],
    extra_env={ "OPENLEPUS_PORT": port.to_string() },
    stdout=Collect,
    stdin=Empty,
    no_wait=true,
    cancel_handler=@process.graceful_cancel(timeout=2000),
  )
  self.child = Some(child)
  errdefer @async.protect_from_cancel(() => self.stop())
  let url = @async.with_timeout(5000, () => line(child))
  self.port = announced_port(url, port)
  self.group.spawn_bg(no_wait=true, allow_failure=true, () => {
    ignore(child.stdout.drop_all())
  })
  "http://127.0.0.1:\{self.port}/"
}

///|
async fn Supervisor::command(self : Supervisor, path : String) -> String {
  match (self.suite, path.split("/").to_array()) {
    (_, ["", "stop"]) => {
      self.stop()
      "ok"
    }
    ("dashboard", ["", "start"]) => self.manager(0)
    ("dashboard", ["", "restart"]) if self.port > 0 => self.manager(self.port)
    ("rescue-subscription", ["", "start", lang, stall]) if lang
      is ("en" | "zh-CN") &&
      stall is ("headers" | "snapshot" | "module" | "upload" | "recovery") => {
      self.stop()
      let child = @process.spawn(
        self.group,
        "tests/e2e/rescue-fixture/_build/native/debug/build/openlepus/rescue-fixture/rescue-fixture.exe",
        [
          self.root + "/js/release/build/openlepus/dashboard",
          self.root + "/pages",
          lang.to_owned(),
          stall.to_owned(),
        ],
        stdin=FeedFromParent,
        stdout=Collect,
        no_wait=true,
      )
      self.child = Some(child)
      errdefer @async.protect_from_cancel(() => self.stop())
      @async.with_timeout(5000, () => line(child))
    }
    ("rescue-subscription", ["", cmd]) if cmd
      is ("requests"
      | "posts"
      | "loads"
      | "retired"
      | "disconnect"
      | "checking"
      | "uploaded"
      | "valid-upload"
      | "idle") => {
      guard self.child is Some(child) else { fail("fixture is not running") }
      @async.with_timeout(2000, () => {
        child.stdin.write(@utf8.encode("\{cmd}\n"))
        line(child)
      })
    }
    _ => fail("unexpected control request")
  }
}

///|
async fn main {
  guard @env.args() is [_, suite, .. flags] &&
    suite is ("dashboard" | "rescue-subscription") else {
    fail("expected a browser suite")
  }
  let root = match @env.get_env_var("OPENLEPUS_BUILD_DIR") {
    None | Some("") => "_build"
    Some(dir) => dir
  }
  guard @env.rand(24) is Some(bytes) else { fail("No random source") }
  let token = @hex.encode(bytes)
  let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_task_group(group => {
    let service = Supervisor::{ group, root, suite, child: None, port: 0, }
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
          let result = service.command(req.path) catch {
            err => {
              if @async.is_being_cancelled() {
                raise err
              }
              println("Service command failed: \{err}")
              conn.send_response(500, "Service command failed")
              return
            }
          }
          conn.send_response(200, "OK")
          conn.write(@utf8.encode(result))
        },
        allow_failure=true,
        max_connections=4,
      )
    })
    ignore(
      @process.run(
        "moon",
        [
          "-C", "tests/e2e/browser", "test", suite, "--target", "js", "--deny-warn",
          ..flags,
        ],
        extra_env={
          "OPENLEPUS_CONTROL": "http://127.0.0.1:\{server.local_addr().port}/",
          "OPENLEPUS_TOKEN": token,
          "OPENLEPUS_ROOT": @env.current_dir().unwrap(),
        },
        accepted_exit_code=c => c == 0,
      ),
    )
  })
}
