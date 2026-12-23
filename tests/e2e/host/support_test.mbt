///|
let root : String = @path.Path(@env.current_dir().unwrap() + "/../../..")
  .normalize()
  .to_string()

///|
struct Run {
  code : Int32
  out : String
  err : String
}

///|
async fn run(
  program : String,
  args : Array[String],
  cwd~ : String = root,
  env~ : Map[String, String] = {},
  timeout~ : Int32 = 30000,
) -> Run {
  @async.with_timeout(timeout, () => {
    let result = @process.run(
      program,
      args,
      cwd~,
      extra_env=env,
      stdout=Collect,
      stderr=Collect,
    )
    {
      code: result.exit_code,
      out: result.stdout_text(),
      err: result.stderr_text(),
    }
  })
}

///|
fn Run::ok(self : Run) -> String raise {
  assert_eq(self.code, 0, msg=self.err)
  self.out
}

///|
async fn tool(
  name : String,
  args : Array[String],
  env~ : Map[String, String] = {},
  cwd~ : String = root,
) -> Run {
  run(
    "moon",
    ["run", root + "/tools/" + name + ".mbtx", "--", ..args],
    env~,
    cwd~,
  )
}

///|
fn s(value : String) -> Json {
  Json::string(value)
}

///|
fn num(value : Int32) -> Json {
  Json::number(value.to_double())
}

///|
fn text(value : Json) -> String raise {
  guard value is String(line) else { fail("expected a string") }
  line
}

///|
/// Exercise the actual helpers still used by guest suites. Only inputs and
/// observations cross the process boundary. Assertions stay in Native.
async fn subject(
  name : String,
  args : Json,
  env~ : Map[String, String] = {},
) -> Json {
  let result = tool("e2e", ["host-subject", name, args.stringify()], env~)
  @json.parse(result.ok())
}

///|
fn contains_all(out : String, expected : Array[String]) -> Unit raise {
  for part in expected {
    assert_true(out.contains(part), msg="missing " + part)
  }
}

///|
fn ordered(out : String, expected : Array[String]) -> Unit raise {
  let mut rest = out[:]
  for part in expected {
    guard rest.find(part) is Some(i) else {
      fail("missing or out of order: " + part)
    }
    rest = rest[i + part.length():]
  }
}

///|
async fn workspace() -> String {
  @fs.tmpdir(prefix="openlepus build | cache-")
}

///|
async fn executable(path : String, command : String) -> Unit {
  @fs.write_text(path, "#!/bin/sh\n" + command + "\n", permission=0o700)
}

///|
fn path_env(dir : String) -> Map[String, String] {
  { "PATH": dir + ":" + @env.get_env_var("PATH").unwrap() }
}

///|
async fn mode(path : String) -> String {
  run("stat", ["-c", "%a", path]).ok().trim().to_owned()
}
