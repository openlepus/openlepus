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
      let (pages, css) = @pages.dashboard_assets()
      fn host(lang : @ui.Locale) -> Bytes {
        for item in pages {
          if item.0 is Host && item.1 == lang {
            return @utf8.encode(item.2)
          }
        }
        abort("missing host page")
      }
      let assets : Assets = {
        paths: Map([(@artifacts.versioned("/app.js", b"app"), "/app.js")]),
        html: host(ZhCN),
        html_en: host(En),
        css: @utf8.encode(css),
        app: b"app",
        compressed: {
          "/app.js": b"\x1f\x8b\x08\x00\x00\x00\x00\x00\x02\x03\x4b\x2c\x28\x00\x00\xcf\x70\x6e\xc9\x03\x00\x00\x00",
        },
        gateway: b"webp",
        mark: b"mark",
        icons: b"svg",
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
          ("/app.js", "text/javascript; charset=utf-8", assets.app),
          ("/gateway.webp", "image/webp", assets.gateway),
          ("/mark.webp", "image/webp", assets.mark),
          ("/icons.svg", "image/svg+xml", assets.icons),
        ] {
        let (res, body) = @http.get(url + path)
        assert_eq(res.code, 200)
        assert_eq(res.headers.get("Content-Type"), Some(mime))
        assert_eq(res.headers.get("Cache-Control"), Some("no-store"))
        assert_eq(body.binary(), content)
      }
      let current = @artifacts.versioned("/app.js", assets.app)
      let (fresh, content) = @http.get(url + current)
      assert_eq(content.binary(), assets.app)
      assert_eq(
        fresh.headers.get("Cache-Control"),
        Some("private, max-age=31536000, immutable"),
      )
      let (stale, _) = @http.get(
        url + @artifacts.versioned("/app.js", b"prior release"),
      )
      assert_eq(stale.code, 404)
      assert_eq(stale.headers.get("Cache-Control"), Some("no-store"))
      let (packed, wire) = @http.get(url + current, headers={
        "Accept-Encoding": "br, gzip",
      })
      assert_eq(packed.headers.get("Content-Encoding"), Some("gzip"))
      assert_eq(wire.binary(), assets.compressed["/app.js"])
      let (plain, source) = @http.get(url + "/app.js", headers={
        "Accept-Encoding": "gzip;q=0",
      })
      assert_eq(plain.headers.get("Content-Encoding"), None)
      assert_eq(source.binary(), assets.app)
      // The Linux parser includes the query in the request path.
      for path in ["/mark.webp", "/app.js"] {
        for suffix in ["?v=1", "/missing"] {
          let (res, _) = @http.get(url + path + suffix)
          assert_eq(res.code, 404)
          assert_eq(res.headers.get("Cache-Control"), Some("no-store"))
        }
        let (res, _) = @http.post_text(url + path, "")
        assert_eq(res.code, 405)
        assert_eq(res.headers.get("Allow"), Some("GET"))
      }
      // Reject invalid subscription requests before opening a reader.
      let events = url + @model.EVENTS_PATH
      let (get, _) = @http.get(events)
      assert_eq(get.code, 405)
      for origin in ["", "https://localhost", url + ".invalid"] {
        let (denied, _) = @http.post_text(events, "{}", headers={
          "Origin": origin,
        })
        assert_eq(denied.code, 403)
      }
      let (wrong_type, _) = @http.post_text(events, "{}", headers={
        "Origin": url,
      })
      assert_eq(wrong_type.code, 400)
      let (malformed, _) = @http.post_text(events, "{", headers={
        "Origin": url,
        "Content-Type": "application/json",
      })
      assert_eq(malformed.code, 400)
      let (listeners, _) = @http.get(url + @model.LISTENERS_PATH)
      assert_eq(listeners.code, 404)
      for table in @model.NetworkTable::all() {
        let (device_only, _) = @http.get(url + table.path())
        assert_eq(device_only.code, 404)
      }
      let (space, _) = @http.get(url + @model.FILESYSTEMS_PATH)
      assert_eq(space.code, 404)
      let (private_data, _) = @http.get(url + @model.PROCESSES_PATH)
      assert_eq(private_data.code, 404)
      for
        action in [
          @model.AdminAction::ServiceRestart,
          ServiceResult,
          ManagerRestart,
          NetworkRestart,
          ManagerResult,
          NetworkResult,
        ] {
        let path = url + action.path()
        let (snapshot, _) = @http.get(path)
        assert_eq(snapshot.code, 404)
        let (restart, _) = @http.post_text(path, "{}")
        assert_eq(restart.code, 405)
      }
      let (media, _) = @http.get(url + @rescue.LINUX_MEDIA_PATH)
      assert_eq(media.code, 404)
      let (summary, _) = @http.get(url + @model.PROC_PREFIX + @model.KERNEL_KEY)
      assert_eq(summary.code, 404)
      for source in @model.ProcSource::all() {
        let (proc, _) = @http.get(url + @model.PROC_PREFIX + source.key())
        assert_eq(proc.code, 404)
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
async test "execution errors return only the localized message and optional receipt" {
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      let server = listen(0)
      defer server.close()
      let cases : Array[(String, String?, @ui.Message)] = [
        ("/wired", Some("wired-request"), SettingsFailed),
        ("/system", Some("system-request"), UpdateFailed),
        ("/optional", None, SettingsFailed),
      ]
      group.spawn_bg(no_wait=true, () => {
        server.run_forever((req, conn) => {
          guard cases.iter().find_first(x => x.0 == req.path)
            is Some((_, operation, key)) else {
            fail("unknown path")
          }
          respond(
            conn,
            req.path,
            receipt_body(locale(req), { operation, decision: Failed(key), }),
          )
        })
      })
      for (path, operation, key) in cases {
        for lang in [@ui.Locale::En, ZhCN] {
          let (res, body) = @http.get("http://\{server.local_addr()}" + path, headers={
            "Accept-Language": lang.tag(),
          })
          assert_eq(res.code, 500)
          assert_eq(res.headers.get("Content-Language"), Some(lang.tag()))
          assert_eq(res.headers.get("Cache-Control"), Some("no-store"))
          assert_eq(res.headers.get("X-OpenLepus-Operation"), operation)
          assert_eq(res.headers.get("X-OpenLepus-Code"), Some(key.code()))
          assert_eq(body.text(), lang.text(key))
        }
      }
    })
  })
}

///|
test "the adapter preserves request status across different activity events" {
  assert_eq(response(Accepted(Saving)), (202, Saving))
  assert_eq(response(Confirmed), (202, UpdateConfirmed))
  assert_eq(response(Restarting), (202, Restarting))
  assert_eq(response(Resetting), (202, Resetting))
  assert_eq(response(Forbidden), (403, LocalOnly))
  assert_eq(response(Conflict(TrialExpired)), (409, TrialExpired))
  assert_eq(response(Invalid(UpdateInvalid)), (422, UpdateInvalid))
  assert_eq(
    response(Unavailable(StorageUnavailable)),
    (503, StorageUnavailable),
  )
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
