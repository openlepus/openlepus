///|
/// Use the guest uptime as an independent clock. The host never writes to
/// UART during the idle window, including when it probes HTTPS.
async test "native UART expires an unattended session while Web remains reachable" {
  board(
    b => {
      async fn uptime() -> Int64 {
        let data = run("curl", [
          "-q",
          "--noproxy",
          "*",
          "-fsS",
          "--cacert",
          @lab.artifact(profile + "/server.crt"),
          "--max-filesize",
          "4096",
          "--max-time",
          "3",
          "https://127.0.0.1:" + b.port + "/api/v1/system",
        ])
        guard @json.parse(@utf8.decode(data))
          is { "uptime_seconds": String(value), .. } else {
          fail("missing guest uptime")
        }
        @string.parse_int64(value)
      }
      b.enter()
      ignore(b.command("status", "Memory total: "))
      let started = @async.now()
      b.web()
      let initial = uptime()
      for minute in 1..<15 {
        @async.sleep(60000)
        b.healthy()
        assert_false(
          b.log.uart.contains("Session timed out") ||
          b.log.uart.contains("init: serial rescue pid="),
        )
        let elapsed = uptime() - initial
        println("idle sample \{minute}, guest elapsed \{elapsed}s")
      }
      ignore(b.expect(["Session timed out"], timeout=120000))
      let elapsed = @async.now() - started
      let guest = uptime() - initial
      println("idle timeout after \{elapsed} ms, guest \{guest}s")
      ignore(b.child_pid("init: serial rescue pid="))
      b.web()
      b.enter()
      b.web()
      b.send("exit")
      ignore(b.child_pid("init: serial rescue pid="))
      assert_true(guest >= 899L && elapsed >= 840000L)
    },
    web=true,
    deadline=1080000,
  )
}
