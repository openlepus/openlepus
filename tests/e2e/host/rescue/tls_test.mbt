///|
async test "UEFI Rescue requires the matching offline trust anchor and host" {
  if @env.get_env_var("OPENLEPUS_RESCUE_TLS_TEST") != Some("1") {
    return
  }
  rescue_lock.acquire()
  defer rescue_lock.release()
  @lab.isolated(timeout=75000, (g, _) => {
    let listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer listener.close()
    let args = rescue_args("rescue-tls")
    args.append([
      "-qmp",
      "tcp:127.0.0.1:" + listener.local_addr().port.to_string(),
      "-netdev",
      "user,id=lan,restrict=on,hostfwd=tcp:127.0.0.1:0-10.0.2.15:443",
      "-device",
      "virtio-net-device,netdev=lan,mac=52:54:00:00:03:01",
    ])
    let vm = @lab.console(g, args)
    defer @async.protect_from_cancel(() => vm.machine.stop())
    let qmp = @lab.MediaMonitor::accept(listener)
    defer qmp.close()
    let port = qmp.forwarded_port(443)
    ignore(vm.until("lwIP listening 10.0.2.15:443", timeout=30000))
    for
      (name, trust, status) in [
        ("rescue.local", false, 60),
        ("router.local", true, 60),
        ("rescue.local", true, 0),
      ] {
      let host = name + ":" + port
      let flags = [
        "-q",
        "--noproxy",
        "*",
        "--max-time",
        "10",
        "-fs",
        "--resolve",
        host + ":127.0.0.1",
      ]
      if trust {
        flags.append(["--cacert", @lab.artifact("rescue-tls/cert.pem")])
      }
      flags.push("https://" + host + "/")
      let result = @process.run("curl", flags, stdout=Collect, accepted_exit_code=c => {
        c == status
      })
      if status == 0 {
        assert_true(result.stdout_text().contains("diagnostics.js"))
      }
    }
  })
}
