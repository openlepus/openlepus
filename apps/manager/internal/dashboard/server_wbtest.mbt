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
        html: @utf8.encode(dashboard_html(false)),
        html_en: @utf8.encode(dashboard_html(false, lang=En)),
        css: @utf8.encode(dashboard_css()),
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
        assert_eq(body.binary(), content)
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
test "the dashboard generates the correct scope, ranges and both palettes" {
  assert_true(dashboard_html(false).contains("本机只读"))
  let guest = dashboard_html(true)
  assert_true(guest.contains("OpenLepus OS"))
  assert_true(guest.contains("客体只读"))
  assert_false(guest.contains("本机只读"))
  for seconds in [60, 300, 900] {
    assert_true(guest.contains("data-range=\"\{seconds}\""))
  }
  let css = dashboard_css()
  assert_true(css.contains("--accent:#3432e8;"))
  assert_true(css.contains("--accent:#b6b6ff;"))
}

///|
test "data, accessibility attributes and text escape markup exactly once" {
  let input = "<雪&\"'>"
  let node = el(Span, attrs=[AriaLabel(input), DataState(input)], [Text(input)])
  let out = StringBuilder()
  node.write(out)
  let escaped = "&lt;雪&amp;&quot;&#39;&gt;"
  assert_eq(
    out.to_string(),
    "<span aria-label=\"\{escaped}\" data-state=\"\{escaped}\">\{escaped}</span>",
  )
}

///|
test "void tags, boolean attributes and SVG preserve their semantics" {
  let page = dashboard_html(false)
  assert_false(page.contains("</img>"))
  assert_true(page.contains(" disabled>"))
  assert_true(page.contains("viewBox=\"0 0 1000 200\""))
  assert_true(page.contains("aria-pressed=\"false\""))
  assert_true(page.contains("data-range=\"60\" aria-pressed=\"true\""))
}

///|
test "typed media rules serialize lengths and theme references" {
  let rule : Rule = MaxWidth(800, [
    Style(".card", [
      Display(Flex),
      Width(Percent(50)),
      Gap(Px(8)),
      Color(Token(Accent)),
    ]),
  ])
  let out = StringBuilder()
  rule.write(out)
  assert_eq(
    out.to_string(),
    "@media (max-width: 800px){.card{display:flex;width:50%;gap:8px;color:var(--accent);}}",
  )
}
