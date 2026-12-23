///|
/// A stopped handle retains its port so existing pages can reconnect.
struct Manager {
  context : Case
  port : Int32
  mut service : Fixture?
}

///|
pub fn Manager::url(self : Manager) -> String {
  "http://127.0.0.1:\{self.port}/"
}

///|
async fn Fixture::terminate(self : Fixture) -> Unit nocancel {
  @async.protect_from_cancel(() => {
    defer self.output.close()
    ignore(self.child.kill())
    if @async.with_timeout_opt(2000, () => self.closed.wait()) is None {
      ignore(self.child.kill(signal="SIGKILL"))
      ignore(self.closed.wait())
    }
  })
}

///|
async fn Case::launch_manager(self : Case, port : Int32) -> (Fixture, Int32) {
  let env = @js.new_object()
  for k, v in @env.get_env_vars() {
    env[k] = @js.any(v)
  }
  env["OPENLEPUS_PORT"] = @js.any(port.to_string())
  let proc = self.spawn(
    build_path("llvm/debug/build/openlepus/manager/manager.exe"),
    [],
    env~,
  )
  errdefer proc.terminate()
  let line = @async.with_timeout(5000, () => proc.line())
  guard line.split("http://127.0.0.1:").to_array() is [_, tail] &&
    tail.split("/").to_array() is [number, _] else {
    fail("Manager did not announce a loopback URL")
  }
  let actual = @string.parse_int(number, radix=10)
  guard actual > 0 && actual <= 65535 && (port == 0 || actual == port) else {
    fail("Manager did not bind the requested port")
  }
  (proc, actual)
}

///|
/// Use defer manager.stop() immediately. The same handle owns each restart.
pub async fn Case::start_manager(self : Case) -> Manager {
  let (proc, port) = self.launch_manager(0)
  { context: self, port, service: Some(proc), }
}

///|
pub async fn Manager::stop(self : Manager) -> Unit nocancel {
  if self.service is Some(proc) {
    self.service = None
    proc.terminate()
  }
}

///|
pub async fn Manager::restart(self : Manager) -> Unit {
  self.stop()
  let (proc, _) = self.context.launch_manager(self.port)
  self.service = Some(proc)
}
