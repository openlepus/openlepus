///|
/// Record a bounded summary on the ephemeral port only. A local run never
/// attempts privilege escalation. A missing capture must not mask a GET error.
async fn loopback_trace(
  group : @async.TaskGroup,
  port : String,
  lines : Array[String],
) -> Unit {
  let hosted = @env.get_env_var("GITHUB_ACTIONS") == Some("true") &&
    @env.get_env_var("RUNNER_ENVIRONMENT") == Some("github-hosted")
  let args = if hosted {
    ["-n", "/usr/bin/timeout", "-k", "1", "25", "/usr/bin/tcpdump"]
  } else {
    []
  }
  args.append([
    "-tt",
    "-nn",
    "-K",
    "-c",
    "96",
    "-i",
    "lo",
    "-p",
    "-l",
    "--immediate-mode",
    "-s",
    "96",
    "ip and tcp and src host 127.0.0.1 and dst host 127.0.0.1 and port " + port,
  ])
  let p = @lab.launch(
    group,
    if hosted {
      "sudo"
    } else {
      "tcpdump"
    },
    args,
    stderr=Collect,
  )
  defer @async.protect_from_cancel(() => p.stop())
  ignore(
    @async.with_timeout_opt(25000, () => {
      let mut size = 0
      while p.child.stdout.text.read_line() is Some(line) {
        size += line.length() + 1
        if size > 65536 {
          break
        }
        lines.push(line.trim().to_owned())
      }
    }),
  )
}

///|
async fn trace_image(dir : String, image : String) -> String {
  @fs.write_text(dir + "/https-trace", "")
  @fs.write_text(
    dir + "/list",
    "file /run/https-trace " + dir + "/https-trace 0444 0 0\n",
  )
  let overlay = @process.run(
    @lab.artifact("kernel/out/usr/gen_init_cpio"),
    ["-t", "0", "-"],
    stdin=FromFile(dir + "/list"),
    stdout=Collect,
    accepted_exit_code=c => c == 0,
  )
  let path = dir + "/trace.cpio"
  @fs.write_binary(
    path,
    @lab.join_bytes([@fs.read_binary(image), overlay.stdout_binary()]),
  )
  path
}
