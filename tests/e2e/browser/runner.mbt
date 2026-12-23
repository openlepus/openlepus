///|
struct Case(@node.TestContext)

///|
struct Fixture {
  child : @child.ChildProcess
  input : @stream.Writable
  output : @js_async.ReadableStream
  closed : @js_async.Promise[Int32]
  context : @node.TestContext
}

///|
/// Start a native module built by tools/e2e.mbtx. Register defer fixture.close()
/// immediately. The fixture writes one line at startup and one per command.
pub fn Case::start_fixture(
  self : Case,
  executable : String,
  args : Array[String],
) -> Fixture {
  let path = "tests/e2e/\{executable}/_build/native/debug/build/\{executable}.exe"
  self.spawn(path, args)
}

///|
fn Case::spawn(
  self : Case,
  path : String,
  args : Array[String],
  env? : @js.Any,
) -> Fixture {
  let Case(context) = self
  let child = @child.spawn(path, args~, env?)
  let closed : @js.PromiseResolvers[Int32] = @js.Promise::withResolvers()
  child.on_close((code, _) => closed.resolve(code.unwrap_or(-1)))
  child.on_error(err => context.diagnostic(err.message))
  child.on_stderr_data(data => context.diagnostic(data.to_string()))
  // Node child pipes are Node streams. Convert stdout to a Web stream for
  // MoonBit's cancellable reader, which preserves partial and buffered lines.
  let input : @stream.Writable = @js.any(child.stdin()).cast()
  input.on("error", err => context.diagnostic(err.to_string()))
  let stdout : @stream.Readable = @js.any(child.stdout()).cast()
  let output = @js_async.ReadableStream::from_js(@js.any(stdout.toWeb()).cast())
  { child, input, output, closed: @js.any(closed.promise).cast(), context, }
}

///|
pub async fn Fixture::close(self : Fixture) -> Unit nocancel {
  @async.protect_from_cancel(() => {
    defer self.output.close()
    ignore(self.input.end())
    match @async.with_timeout_opt(2000, () => self.closed.wait()) {
      Some(0) => ()
      Some(code) => fail("fixture exited with status \{code}")
      None => {
        ignore(self.child.kill(signal="SIGKILL"))
        ignore(self.closed.wait())
        fail("fixture did not stop on EOF")
      }
    }
  })
}

///|
pub async fn Fixture::line(self : Fixture) -> String {
  guard self.output.read_until("\n") is Some(line) else {
    fail("fixture closed before replying")
  }
  line
}

///|
pub async fn Fixture::ask(self : Fixture, command : String) -> String {
  ignore(self.input.write(@js.any(command + "\n")))
  // A stalled control pipe must not block diagnostics during cancellation.
  @async.with_timeout(2000, () => self.line())
}

///|
pub async fn Fixture::count(self : Fixture, name : String) -> Int32 {
  @string.parse_int(self.ask(name), radix=10)
}

///|
pub async fn Fixture::act(self : Fixture, command : String) -> Unit {
  assert_eq(self.ask(command), "ok")
}

///|
/// Register one independently selectable Node test with a fresh Chrome process.
pub fn browser_test(
  name : String,
  timeout~ : Int32 = 20000,
  run : async (Case, @playwright.Browser) -> Unit,
) -> Unit {
  @node.test_(name, context => {
    @async.with_timeout(timeout, () => {
      let browser = @playwright.Engine::Chromium
        .driver()
        .launch(channel="chrome")
      defer @async.protect_from_cancel(() => browser.close())
      run(Case(context), browser)
    })
  })
}

///|
pub fn Fixture::diagnostic(self : Fixture, message : String) -> Unit {
  self.context.diagnostic(message)
}

///|
pub fn build_path(relative : String) -> String {
  let root = match @env.get_env_var("OPENLEPUS_BUILD_DIR") {
    None | Some("") => "_build"
    Some(dir) => dir
  }
  "\{root}/\{relative}"
}

///|
pub fn service_test(name : String, run : async (Case) -> Unit) -> Unit {
  @node.test_(name, context => {
    @async.with_timeout(20000, () => run(Case(context)))
  })
}
