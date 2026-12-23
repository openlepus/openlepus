///|
let access = "OLHTTPS stage=complete status=200"

///|
async fn trace(events : Json) -> Json {
  subject("https", { "events": events })
}

///|
async test "unmodified device images do not expect a proxy trace" {
  guard subject("https", {
      "proxyExpected": false,
      "events": [["serial", s(access)], ["report", "ok"], ["proxy"]],
    })
    is [String(out), false] else {
    fail("unexpected proxy")
  }
  assert_true(out.contains("proxy=off "))
}

///|
async test "a failed request can collect one late proxy record before teardown" {
  guard trace([
      ["drain"],
      ["proxy"],
      ["serial", s(access)],
      ["wait"],
      ["report", "close"],
    ])
    is [false, String(out)] else {
    fail("early proxy")
  }
  assert_true(out.contains(access))
  guard trace([["drain"], ["wait"], ["proxy"], ["report", "cancelled"]])
    is [false, String(silent)] else {
    fail("silent proxy")
  }
  assert_true(silent.has_prefix("HTTPS cancelled "))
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
  let result = subject("https", {
    "socket": { "protocol": "TLSv1.3", "bytesRead": 0, "bytesWritten": 134 },
    "events": [
      ["serial", "init: ready pid=1"],
      ["serial", "init: owner pid=10"],
      ["serial", "init: started pid=11"],
      ["serial", "OpenLepus OS  manager ready"],
      ["serial", "startup https"],
      ["serial", "routing ready wan=eth1 lan=eth0"],
      ["request"],
      ["req", "socket"],
      ["tcp", "connect"],
      ["tcp", "secureConnect"],
      ["req", "finish"],
      ["error", "req", reset],
      ["proxy"],
      ["report", reset],
      ["serial", s(access)],
      ["serial", "init: reaped pid=20 status=143"],
      ["serial", "init: reaped pid=11 status=137"],
      ["serial", "init: started pid=22"],
      ["tcp", "close", false],
      ["req", "close"],
      ["proxy"],
      ["report", reset],
    ],
  })
  guard result is [true, false, String(first), true, String(out)] else {
    fail("error identity or proxy state changed")
  }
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
    let events : Array[Json] = [["request"], ["req", "response"], ["data"]]
    if outcome == "aborted" {
      events.push(["res", "aborted"])
      events.push(["error", "res", { "code": "ECONNRESET", "syscall": "read" }])
    } else {
      events.push(["res", "end"])
    }
    events.push(["res", "close"])
    events.push(["report", s(outcome)])
    let complete = outcome == "complete"
    let result = subject("https", {
      "response": { "statusCode": 200, "complete": Json::boolean(complete) },
      "events": Json::array(events),
    })
    let out = match (outcome, result) {
      ("aborted", [0, true, String(log)]) => {
        ordered(log, ["aborted complete=false ", "res-error=ECONNRESET/read"])
        log
      }
      ("complete" | "incomplete", [0, String(log)]) => {
        assert_true(log.contains("end complete=\{complete}"))
        log
      }
      _ => fail("trace consumed data or error")
    }
    assert_true(out.contains("response=200 ") && out.has_suffix(":res-close"))
  }
}

///|
async test "track the listener lifetime independently of manager and owner" {
  guard trace([
      ["serial", "init: started pid=11"],
      ["serial", "/router httpd pid=12"],
      ["serial", "init: reaped pid=12 status=137"],
      ["serial", "/router httpd pid=13"],
      ["report", "close"],
    ])
    is [String(log)] else {
    fail("missing trace")
  }
  ordered(log, [":manager=11 ", ":proxy=12 ", ":proxy-exit=137 ", ":proxy=13"])
  assert_true(log.has_suffix(":proxy=13"))
}

///|
async test "MoonTLS reports only ordered first-request stages and completes after the body" {
  let events : Array[Json] = [["serial", "https ready"]]
  for
    stage in [
      "accept", "tls", "request", "upstream", "response status=200", "tls", "response status=404",
      "complete", "complete status=200 extra", "complete status=999", "complete status=200\nAuthorization: Basic user",
    ] {
    events.push(["serial", s("OLHTTPS stage=" + stage)])
  }
  events.append([
    ["proxy"],
    ["drain"],
    ["serial", s(access)],
    ["wait"],
    ["serial", "OLHTTPS stage=complete status=500"],
    ["proxy"],
    ["report", "ok"],
  ])
  guard trace(Json::array(events)) is [false, true, String(out)] else {
    fail("unexpected completion")
  }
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
  let m = s("init: started pid=12")
  let w = s("/router httpd pid=18")
  let r = s("https ready")
  let inputs : Array[Json] = [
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
  guard subject(
      "roles",
      Json::array(inputs.map(lines => ([false, lines] : Json))),
    )
    is Array(results) else {
    fail("missing roles")
  }
  assert_eq(results.length(), inputs.length())
  for i, result in results {
    if i < 2 {
      assert_eq(result, Json::null())
    } else {
      assert_true(result is { "error": String(_), .. })
    }
  }
}

///|
async test "embedded wired startup requires the named HTTPS worker" {
  assert_true(
    subject("roles", [
      [
        true,
        [
          "init: started pid=12", "/router httpd pid=19", "/sbin/httpd httpd pid=18",
          "https ready",
        ],
      ],
      [true, ["init: started pid=12", "/router httpd pid=18", "https ready"]],
    ])
    is [Null, { "error": String(_), .. }],
  )
}

///|
async test "bounded output rejects arbitrary fields, ignores later requests and keeps the first error" {
  let secret = "secret\nAuthorization: Basic user"
  let value = s(secret)
  let events : Array[Json] = []
  for
    line in [
      secret,
      "init: started pid=11 " + secret,
      "OpenLepus OS  manager ready" + secret,
      access + secret,
    ] {
    events.push(["serial", s(line)])
  }
  for _ in 0..<1000 {
    events.push(["serial", "init: started pid=11"])
  }
  events.append([
    ["serial", s(access)],
    ["request"],
    ["req", "socket"],
    ["tcp", "secureConnect"],
    [
      "error",
      "tcp",
      {
        "message": value,
        "code": "ERR_SSL_TLSV1_ALERT_INTERNAL_ERROR",
        "syscall": value,
      },
    ],
    ["later"],
    ["report", { "code": value, "message": value }],
  ])
  let result = subject("https", {
    "events": Json::array(events),
    "request": { "path": value, "headers": { "authorization": value } },
    "socket": { "protocol": value, "bytesRead": value, "bytesWritten": -1 },
  })
  guard result is [true, [], String(out)] else {
    fail("error consumed or later request observed")
  }
  assert_true(out.length() < 1024)
  for part in ["secret", "Authorization", "http:", "https:", "\r", "\n"] {
    assert_false(out.contains(part))
  }
  ordered(out, ["serial-limit ", "OLHTTPS ", "secureConnect=? "])
  assert_true(out.has_suffix("socket-error=ERR_SSL_TLSV1_ALERT_INTERNAL_ERROR"))
}
