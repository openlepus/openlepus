///|
let probe_lock : @async.Mutex = @async.Mutex()

///|
let probe_ready : Ref[Bool] = Ref(false)

///|
/// Share only the compiled probe within this host test executable.
/// Failed or cancelled builds leave the next caller free to try again.
pub async fn build_probe() -> Unit {
  probe_lock.acquire()
  defer probe_lock.release()
  if probe_ready.val {
    return
  }
  ignore(
    @process.run(
      "moon",
      ["-C", "tests/e2e/browser", "build", "routing/probe", "--deny-warn"],
      cwd=root,
      accepted_exit_code=c => c == 0,
    ),
  )
  probe_ready.val = true
}

///|
/// Run the Playwright client while the Native test owns the guest. Commands
/// are serialized because two consumers cannot share one serial cursor.
pub async fn run_browser(
  group : @async.TaskGroup,
  args : Array[String],
  extra_env : Map[String, String],
  dispatch : async (String, String) -> String,
) -> Unit {
  guard @env.rand(24) is Some(bytes) else { fail("missing entropy") }
  let token = @hex.encode(bytes)
  let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let failure : Ref[Error?] = Ref(None)
  let lock = @async.Mutex()
  group.spawn_bg(no_wait=true, () => {
    server.run_forever(
      (req, conn) => {
        guard req.meth is Post && req.headers.get("X-Runner") == Some(token) else {
          conn.send_response(403, "Forbidden")
          return
        }
        let body = @utf8.decode(conn.read_all())
        lock.acquire()
        defer lock.release()
        let result = dispatch(req.path, body) catch {
          err => {
            failure.val = Some(err)
            println(err)
            conn.send_response(500, "Native fixture failed")
            return
          }
        }
        conn.send_response(200, "OK")
        conn.write(@utf8.encode(result))
      },
      max_connections=4,
    )
  })
  let env = extra_env.copy()
  env["OPENLEPUS_CONTROL"] = "http://127.0.0.1:\{server.local_addr().port}/"
  env["OPENLEPUS_TOKEN"] = token
  env["OPENLEPUS_ROOT"] = root
  ignore(
    @process.run(
      "moon",
      ["-C", "tests/e2e/browser", ..args],
      cwd=root,
      extra_env=env,
      accepted_exit_code=c => c == 0,
    ),
  )
  if failure.val is Some(err) {
    raise err
  }
}
