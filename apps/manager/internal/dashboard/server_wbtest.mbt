///|
async test "a watcher gap triggers a fresh snapshot and bounded retries until a real event" {
  let mut attempts = 0
  let reads : Array[Int32] = []
  let delays : Array[Int32] = []
  observe_network(
    (changed, ready) => {
      attempts += 1
      if attempts == 1 || attempts == 3 || attempts == 10 {
        ready()
      }
      if attempts == 10 {
        changed()
      }
      raise Failure("watch interrupted")
    },
    () => reads.push(attempts),
    ms => {
      delays.push(ms)
      if attempts == 10 {
        raise Failure("done")
      }
    },
  ) catch {
    Failure("done") => ()
    err => raise err
  }
  assert_eq(delays, [50, 100, 200, 400, 800, 1600, 3200, 5000, 5000, 50])
  assert_eq(reads, [1, 3, 10, 10, 10])
}

///|
test "the VM entry point alone selects the isolated NIC" {
  assert_eq(bind_ip(false), "127.0.0.1")
  assert_eq(bind_ip(true), "10.0.2.15")
}

///|
async test "local HTTP serves the client and never substitutes a sample after a failure" {
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      let server = listen(0)
      defer server.close()
      let assets : Assets = {
        html: @utf8.encode(@pages.Host.html()),
        html_en: @utf8.encode(@pages.Host.html(lang=En)),
        css: @utf8.encode(@pages.dashboard_css()),
        transfer: b"transfer",
        loader: b"loader",
        gateway: b"webp",
        mark: b"mark",
        icons: b"svg",
        wasm: b"wasm",
      }
      let mut calls = 0
      let sample : @model.SystemStatus = {
        hostname: "demo",
        uptime_seconds: 23UL,
        memory_total_bytes: 8589934592UL,
        memory_available_bytes: 1UL,
      }
      group.spawn_bg(no_wait=true) <| () => {
        serve(server, assets, () => {
          calls += 1
          if calls > 1 {
            raise Failure("unavailable")
          }
          sample
        })
      }
      let url = "http://\{server.local_addr()}"
      for
        (path, mime, content) in [
          ("/", "text/html; charset=utf-8", assets.html),
          ("/style.css", "text/css; charset=utf-8", assets.css),
          ("/transfer.js", "text/javascript; charset=utf-8", assets.transfer),
          ("/bridge.js", "text/javascript; charset=utf-8", assets.loader),
          ("/gateway.webp", "image/webp", assets.gateway),
          ("/mark.webp", "image/webp", assets.mark),
          ("/icons.svg", "image/svg+xml", assets.icons),
          ("/web.wasm", "application/wasm", assets.wasm),
        ] {
        let (res, body) = @http.get(url + path)
        assert_eq(res.code, 200)
        assert_eq(res.headers.get("Content-Type"), Some(mime))
        assert_eq(res.headers.get("Cache-Control"), Some("no-cache"))
        assert_eq(body.binary(), content)
      }
      // The Linux parser includes the query in the request path.
      for path in ["/mark.webp", "/transfer.js"] {
        for suffix in ["?v=1", "/missing"] {
          let (res, _) = @http.get(url + path + suffix)
          assert_eq(res.code, 404)
          assert_eq(res.headers.get("Cache-Control"), Some("no-store"))
        }
        let (res, _) = @http.post_text(url + path, "")
        assert_eq(res.code, 405)
        assert_eq(res.headers.get("Allow"), Some("GET"))
      }
      let (missing, _) = @http.get(url + "/missing")
      assert_eq(missing.code, 404)
      assert_eq(calls, 0)
      let (ok, body) = @http.get(url + @model.SYSTEM_PATH)
      assert_eq(ok.code, 200)
      assert_eq(ok.headers.get("Cache-Control"), Some("no-store"))
      assert_eq(ok.headers.get("Content-Type"), Some("application/json"))
      assert_eq(body.text(), sample.encode())
      let (failed, empty) = @http.get(url + @model.SYSTEM_PATH)
      assert_eq(failed.code, 503)
      assert_eq(failed.headers.get("Cache-Control"), Some("no-store"))
      assert_eq(empty.text(), "系统状态暂不可用")
      assert_eq(failed.headers.get("X-OpenLepus-Code"), Some("unavailable"))
      let (english, msg) = @http.get(url + "/missing", headers={
        "Accept-Language": "en-US",
      })
      assert_eq(english.headers.get("Content-Language"), Some("en"))
      assert_eq(english.headers.get("X-OpenLepus-Code"), Some("not_found"))
      assert_eq(msg.text(), "Resource not found.")
    })
  })
}

///|
async test "failed configuration and system requests return their own activity receipt" {
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      let server = listen(0)
      defer server.close()
      let wired = activity(Wired)
      let system = activity(SystemConfirm)
      guard wired.operation is Some(_) &&
        system.operation is Some(_) &&
        wired.operation != system.operation else {
        fail("missing operation IDs")
      }
      group.spawn_bg(no_wait=true, () => {
        server.run_forever((req, conn) => {
          let (log, message) : (Activity, @ui.Message) = if req.path == "/wired" {
            (wired, SettingsFailed)
          } else {
            (system, UpdateFailed)
          }
          let result : Unit? = log.attempt(req, conn, message, () => {
            fail("synthetic private details")
          })
          assert_true(result is None)
        })
      })
      for (path, log) in [("/wired", wired), ("/system", system)] {
        let (res, body) = @http.get("http://\{server.local_addr()}" + path)
        assert_eq(res.code, 500)
        assert_eq(res.headers.get("X-OpenLepus-Operation"), log.operation)
        assert_eq(log.last, Some(Failed))
        assert_false(body.text().contains("synthetic private details"))
      }
    })
  })
}

///|
test "ports are decimal and cannot change the listen address" {
  assert_eq(port("0").to_int(), 0)
  assert_eq(port("65535").to_int(), 65535)
  for arg in ["", "65536", "-1", "1_000", "0x80", "0.0.0.0:80"] {
    try port(arg) catch {
      _ => ()
    } noraise {
      _ => fail("invalid port accepted")
    }
  }
}

///|
test "network confirmations retain the browser's activation identity" {
  for kind in [@model.NetworkKind::Wired, Wireless] {
    let ack : @model.Confirmation = { trial_id: "active", deadline: 100, }
    guard decode_change(ack.encode(), kind, Confirm)
      is Confirm(resource, received) else {
      fail("missing confirmation")
    }
    assert_eq((resource, received), (kind, ack))
    guard decode_change("100", kind, Confirm) is Confirm(_, legacy) else {
      fail("missing legacy rejection")
    }
    assert_false(legacy.matches(Some("active"), 100))
  }
}
