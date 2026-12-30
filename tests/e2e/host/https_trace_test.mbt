///|
let access = "OLHTTPS stage=complete status=200"

///|
async test "unmodified device images do not expect a proxy trace" {
  let t = @shared.new_https(false)
  @shared.serial(t, access, 1)
  assert_false(@shared.proxy(t))
  let out = diagnostic(t, "ok")
  assert_true(out.contains("proxy=off "))
}

///|
async test "a failed request can collect one late proxy record before teardown" {
  let t = @shared.new_https(true)
  assert_false(@shared.proxy(t))
  @async.with_task_group(group => {
    let signal = @cond_var.Cond()
    group.spawn_bg(() => {
      @async.sleep(1)
      @shared.serial(t, access, 1)
      signal.broadcast()
    })
    @async.with_timeout(250, () => {
      while !@shared.proxy(t) {
        signal.wait()
      }
    })
  })
  assert_true(diagnostic(t, "close").contains(access))
  let silent = @shared.new_https(true)
  assert_false(@shared.proxy(silent))
  assert_true(diagnostic(silent, "cancelled").has_prefix("HTTPS cancelled "))
}

///|
fn diagnostic(t : @shared.Https, outcome : Json) -> String {
  @shared.https_report(t, outcome, "22.1.0", "3.5.1+build")
}

///|
fn version(value : StringView) -> Bool {
  let parts = value.split(".").to_array()
  parts.length() == 3 &&
  parts.all(p => !p.is_empty() && p.iter().all(c => c is ('0'..<='9')))
}

///|
async test "guest and client observations share a clock and distinguish TLS from a response" {
  let reset : Json = {
    "code": "ECONNRESET",
    "message": "socket hang up",
    "onEnd": true,
  }
  let t = @shared.new_https(true)
  for
    i, line in [
      "init: ready pid=1", "init: owner pid=10", "init: started pid=11", "OpenLepus Router  manager ready",
      "startup https", "routing ready wan=eth1 lan=eth0",
    ] {
    @shared.serial(t, line, i + 1)
  }
  assert_true(@shared.attach(t, 7))
  for i, event in ["socket", "connect", "secureConnect", "finish", "EOF"] {
    @shared.client(t, i + 8, event, "TLSv1.3", 0, 134)
  }
  @shared.client(t, 13, "req-error", reset, 0, 134)
  assert_false(@shared.proxy(t))
  let first = diagnostic(t, reset)
  @shared.serial(t, access, 14)
  @shared.serial(t, "init: reaped pid=20 status=143", 15)
  @shared.serial(t, "init: reaped pid=11 status=137", 15)
  @shared.serial(t, "init: started pid=22", 16)
  @shared.client(t, 17, "socket-close", null, 0, 134)
  @shared.client(t, 18, "req-close", null, 0, 134)
  assert_true(@shared.proxy(t))
  let out = diagnostic(t, reset)
  guard first.split(" ").to_array()
    is ["HTTPS", "ECONNRESET/hangup", node, ssl, ..] else {
    fail("missing versions")
  }
  assert_true(node.has_prefix("node=") && version(node[5:]))
  assert_true(ssl.has_prefix("openssl=") && version(ssl[8:]))
  assert_true(
    first.has_suffix(
      "1:pid1 2:owner=10 3:manager=11 4:http-listener 5:https 6:routing 7:request 8:socket 9:connect 10:secureConnect=TLSv1.3 11:finish 12:EOF 13:req-error=ECONNRESET/hangup",
    ),
  )
  assert_true(out.contains("proxy=true bytesRead=0 bytesWritten=134"))
  assert_true(
    out.has_suffix(
      "14:" +
      access +
      " 15:manager-exit=137 16:manager=22 17:socket-close 18:req-close",
    ),
  )
  assert_false(out.contains("response=") || out.contains("143"))
}

///|
async test "separate complete, truncated and aborted responses without consuming data or errors" {
  for outcome in ["complete", "incomplete", "aborted"] {
    let t = @shared.new_https(true)
    assert_true(@shared.attach(t, 0))
    @shared.client(t, 1, "response", 200, null, null)
    let complete = outcome == "complete"
    if outcome == "aborted" {
      @shared.client(t, 2, "aborted", false, null, null)
      @shared.client(
        t,
        3,
        "res-error",
        { "code": "ECONNRESET", "syscall": "read" },
        null,
        null,
      )
    } else {
      @shared.client(t, 2, "end", Json::boolean(complete), null, null)
    }
    @shared.client(t, 4, "res-close", null, null, null)
    let out = diagnostic(t, s(outcome))
    if outcome == "aborted" {
      ordered(out, ["aborted complete=false ", "res-error=ECONNRESET/read"])
    } else {
      assert_true(out.contains("end complete=\{complete}"))
    }
    assert_true(out.contains("response=200 ") && out.has_suffix(":res-close"))
  }
}

///|
async test "track the listener lifetime independently of manager and owner" {
  let t = @shared.new_https(true)
  for
    i, line in [
      "init: started pid=11", "/router httpd pid=12", "init: reaped pid=12 status=137",
      "/router httpd pid=13",
    ] {
    @shared.serial(t, line, i)
  }
  let log = diagnostic(t, "close")
  ordered(log, [":manager=11 ", ":proxy=12 ", ":proxy-exit=137 ", ":proxy=13"])
  assert_true(log.has_suffix(":proxy=13"))
}

///|
async test "MoonTLS reports only ordered first-request stages and completes after the body" {
  let t = @shared.new_https(true)
  @shared.serial(t, "https ready", 0)
  for
    stage in [
      "accept", "tls", "request", "upstream", "response status=200", "tls", "response status=404",
      "complete", "complete status=200 extra", "complete status=999", "complete status=200\nAuthorization: Basic user",
    ] {
    @shared.serial(t, "OLHTTPS stage=" + stage, 1)
  }
  assert_false(@shared.proxy(t))
  @shared.serial(t, access, 2)
  @shared.serial(t, "OLHTTPS stage=complete status=500", 3)
  assert_true(@shared.proxy(t))
  let out = diagnostic(t, "ok")
  ordered(out, [
    ":https-ready ", "stage=accept ", "stage=tls ", "stage=request ", "stage=upstream ",
    "stage=response status=200 ", "stage=complete status=200",
  ])
  assert_true(out.has_suffix(access))
  assert_eq(out.split("OLHTTPS").to_array().length(), 7)
  for
    part in ["Authorization", "extra", "status=404", "status=500", "status=999"] {
    assert_false(out.contains(part))
  }
}

///|
async test "wired startup requires a single manager and a distinct ready HTTPS process" {
  let m = "init: started pid=12"
  let w = "/router httpd pid=18"
  let r = "https ready"
  let inputs : Array[Array[String]] = [
    [m, w, r],
    [w, r, m],
    [w, r],
    [m, r],
    [m, w],
    [m, w, r, "init: started pid=13"],
    [m, w, r, "/router httpd pid=19"],
    [m, w, r, r],
    [m, "/router httpd pid=12", r],
    [m, "/router https pid=18", r],
    [m, "/router httpd pid=18 extra", r],
  ]
  for i, lines in inputs {
    assert_eq(valid_roles(false, lines), i < 2)
  }
}

///|
fn valid_roles(embedded : Bool, lines : Array[String]) -> Bool {
  let roles = @shared.new_roles(embedded)
  for line in lines {
    @shared.role_line(roles, line)
  }
  !@shared.role_report(roles).is_empty()
}

///|
async test "embedded wired startup requires the named HTTPS worker" {
  assert_true(
    valid_roles(true, [
      "init: started pid=12", "/router httpd pid=19", "/sbin/httpd httpd pid=18",
      "https ready",
    ]),
  )
  assert_false(
    valid_roles(true, [
      "init: started pid=12", "/router httpd pid=18", "https ready",
    ]),
  )
}

///|
async test "bounded output rejects arbitrary fields, ignores later requests and keeps the first error" {
  let secret = "secret\nAuthorization: Basic user"
  let value = s(secret)
  let t = @shared.new_https(true)
  for
    line in [
      secret,
      "init: started pid=11 " + secret,
      "OpenLepus Router  manager ready" + secret,
      access + secret,
    ] {
    @shared.serial(t, line, 0)
  }
  for i in 0..<1000 {
    @shared.serial(t, "init: started pid=11", i)
  }
  @shared.serial(t, access, 1001)
  assert_true(@shared.attach(t, 1002))
  @shared.client(t, 1003, "socket", null, value, -1)
  @shared.client(t, 1004, "secureConnect", value, value, -1)
  @shared.client(
    t,
    1005,
    "socket-error",
    {
      "message": value,
      "code": "ERR_SSL_TLSV1_ALERT_INTERNAL_ERROR",
      "syscall": value,
    },
    value,
    -1,
  )
  assert_false(@shared.attach(t, 1006))
  let out = diagnostic(t, { "code": value, "message": value })
  assert_true(out.length() < 1024)
  for part in ["secret", "Authorization", "http:", "https:", "\r", "\n"] {
    assert_false(out.contains(part))
  }
  ordered(out, ["serial-limit ", "OLHTTPS ", "secureConnect=? "])
  assert_true(out.has_suffix("socket-error=ERR_SSL_TLSV1_ALERT_INTERNAL_ERROR"))
}
