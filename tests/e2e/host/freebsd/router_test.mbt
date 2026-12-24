///|
/// tests/freebsd/verify.sh enters the disposable client's namespaces first.
/// Never run the DHCP client from a normal checkout.
async test "FreeBSD router trials and management recovery" {
  guard @env.get_env_var("OPENLEPUS_FREEBSD_LAB") is Some(dir) &&
    dir.has_prefix("/") &&
    @fs.exists(dir + "/ns.pid") &&
    @fs.exists(dir + "/console.sock") else {
    fail("use tests/freebsd/verify.sh")
  }
  let pid = @fs.read_text(dir + "/ns.pid").trim().to_owned()
  guard !pid.is_empty() && pid.iter().all(c => c is ('0'..<='9')) else {
    fail("invalid namespace PID")
  }
  async fn exec_cmd(
    exe : String,
    args : Array[String],
    stdin : @process.ProcessInput,
  ) -> String {
    @process.run(exe, args, cwd=dir, stdin~, stdout=Collect, accepted_exit_code=code => {
      code == 0
    }).stdout_text()
  }
  async fn command(exe : String, args : Array[String]) -> String {
    exec_cmd(exe, args, Empty)
  }
  let ns = command("readlink", ["/proc/self/ns/net"])
  assert_eq(ns, command("readlink", ["/proc/" + pid + "/ns/net"]))
  assert_not_eq(ns, command("readlink", ["/proc/1/ns/net"]))
  async fn console(script : String) -> Unit {
    let (input, writer) = @process.write_to_process()
    defer input.close()
    writer.write(@utf8.encode("/bin/sh /" + script + "\r"))
    writer.close()
    ignore(
      exec_cmd(
        "socat",
        ["-t", "1", "-", "UNIX-CONNECT:console.sock"],
        Shared(input),
      ),
    )
    @async.sleep(900)
  }
  @async.with_timeout(240000, () => {
    @async.with_task_group(group => {
      @lab.run_browser(
        group,
        ["run", "freebsd", "--target", "js", "--deny-warn", "--", dir],
        Map([]),
        (path, body) => {
          assert_eq(path, "/freebsd")
          match body.split(" ").map(s => s.to_owned()).to_array() {
            ["renew", n, tag] if n is ("42" | "43" | "44") &&
              tag.iter().all(c => c is ('a'..<='z' | 'A'..<='Z' | '0'..<='9')) =>
              println(command("bash", ["client", n, tag]))
            ["stop", n] if n is ("43" | "44") => {
              console("haltmgr")
              console("status")
              assert_eq(
                command("curl", [
                  "--noproxy",
                  "*",
                  "-sS",
                  "--cacert",
                  "root/etc/admin.crt",
                  "-o",
                  "/dev/null",
                  "-w",
                  "%{http_code}",
                  "--max-time",
                  "5",
                  "https://10." + n + ".0.1/api/v1/system",
                ]),
                "502",
              )
            }
            ["restart"] => {
              console("manager")
              console("status")
            }
            ["status"] => console("status")
            ["verify"] => {
              let log = @utf8.decode_lossy(@fs.read_binary(dir + "/boot.log"))
              guard log
                .split("# /bin/sh /status")
                .to_array()
                .last()
                .unwrap()
                .split_once("DEAD m ")
                is Some((_, tail)) &&
                tail[0] is ('0'..<='9') else {
                fail("missing dead manager status")
              }
            }
            _ => fail("unexpected FreeBSD action")
          }
          ""
        },
      )
    })
  })
}
