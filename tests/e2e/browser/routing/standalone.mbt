///|
async fn rescue_assets(
  client : @pw.APIRequestContext,
  origin : String,
  _dedicated : Bool,
) -> Unit {
  for
    (name, mime, cache) in [
      ("mark.webp", "image/webp", None),
      ("transfer.js", "text/javascript", Some("no-store")),
    ] {
    let url = origin + "/" + name
    let expected = @hex.decode(option(name))
    for suffix in ["", "?v=1", "/missing"] {
      let reply = client.get(url + suffix, timeout=10000)
      if suffix != "/missing" {
        assert_eq(reply.status(), 200)
        assert_eq(reply.headers()["content-type"], mime)
        assert_eq(reply.headers().get("cache-control"), cache)
        assert_true(reply.body() == expected)
      } else {
        assert_eq(reply.status(), 404)
        assert_true(reply.body().is_empty())
      }
    }
    let denied = client.post(url, data="")
    assert_eq(denied.status(), 405)
    assert_eq(denied.headers()["allow"], "GET")
    assert_true(denied.body().is_empty())
  }
}

///|
async fn idle_page(view : @pw.Page) -> Unit {
  view.locator("#activity[data-state=idle]").wait_for(state=Attached)
}

///|
async fn media_scan(
  browser : @pw.Browser,
  page : @pw.Page,
  origin : String,
  kind : String,
  state : String,
) -> Unit {
  assert_eq(page.locator("h1").get_attribute("data-state"), Some("unverified"))
  page.locator("#language").click()
  page.wait_for_url(origin + "/en")
  idle_page(page)
  let before = page.locator("h1").text_content()
  let observer = browser.new_page()
  ignore(observer.goto(origin))
  idle_page(observer)
  assert_eq(
    observer.locator("h1").get_attribute("data-state"),
    Some("unverified"),
  )
  let waiting = if kind == "blank" {
    let trace = []
    let listeners : Array[@pw.Subscription] = []
    defer (for item in listeners {
      item.dispose()
    })
    for view in [page, observer] {
      let url = view.url()
      listeners.push(
        view.on_response(r => {
          if r.url() == origin + "/events" {
            trace.push(url + " status " + r.status().to_string())
          }
        }),
      )
      listeners.push(
        view.on_request_failed(r => {
          if r.url() == origin + "/events" {
            trace.push(url + " failed")
          }
        }),
      )
      listeners.push(view.on_page_error(e => trace.push(url + " " + e)))
    }
    act("pause")
    {
      defer @async.protect_from_cancel(() => act("resume"))
      observer.locator("#activity[data-state=stale]").wait_for(timeout=22000)
      assert_true(observer.locator("#check").is_disabled())
    }
    errdefer @async.protect_from_cancel(() => {
      println(trace.join("\n"))
      for view in [page, observer] {
        println(
          view.url() +
          " " +
          view
          .locator("#activity")
          .get_attribute("data-state")
          .unwrap_or("unknown") +
          " disabled=" +
          view.locator("#check").is_disabled().to_string(),
        )
      }
    })
    @async.with_timeout(10000, () => {
      for view in [page, observer] {
        view.locator("#check:enabled").wait_for()
      }
    })
    None
  } else {
    let third = browser.new_page()
    let mut status = 0
    let listener = third.on_response(r => {
      if r.url() == origin + "/events" {
        status = r.status()
      }
    })
    defer listener.dispose()
    ignore(third.goto(origin))
    third.locator("#activity[data-state=stale]").wait_for()
    // Stale is also the initial page state, before any events response.
    assert_eq(response_status(() => status), 503)
    assert_true(third.locator("#check").is_disabled())
    Some(third)
  }
  let headings = [
    page.locator("h1").element_handle(),
    observer.locator("h1").element_handle(),
  ]
  act("unchanged")
  let mut status = 0
  let response = page.on_response(r => {
    if r.url() == origin + "/en/check" {
      status = r.status()
    }
  })
  defer response.dispose()
  page.locator("#check").click()
  let result = "h1[data-state=" + state + "]"
  for i, view in [page, observer] {
    view.locator(result).wait_for()
    assert_true(headings[i].is_visible())
    assert_eq(view.locator("h1").count(), 1)
    headings[i].dispose()
    assert_eq(view.locator("#check").count(), 0)
  }
  // Scan events can reach both pages before the POST response callback.
  assert_eq(response_status(() => status), 204)
  let seen = observer.locator("h1").text_content().unwrap()
  let scanned = page.locator("h1").text_content().unwrap()
  assert_true(!seen.trim().is_empty() && !scanned.trim().is_empty())
  assert_not_eq(Some(scanned), before)
  assert_not_eq(scanned, seen)
  observer.close()
  if waiting is Some(third) {
    let after = control("read")
    third.locator(result).wait_for(timeout=10000)
    assert_eq(third.locator("#check").count(), 0)
    assert_eq(control("read"), after)
    third.close()
  }
  assert_eq(page.url(), origin + "/en")
  act("scanned")
  page.locator("#language").click()
  page.wait_for_url(origin + "/")
  idle_page(page)
  assert_eq(page.locator("h1").text_content(), Some(seen))
}

///|
async fn standalone(browser : @pw.Browser, origin : String) -> Unit {
  let page = browser.new_page(
    viewport=Record(
      @pw.BrowserNewPageOptionViewportRecord::new(width=390, height=844),
    ),
  )
  let api = page.request()
  let dedicated = option("RESCUE_DEDICATED") == "1"
  let state = option("MEDIA")
  let kind = option("DISK")
  if kind == "missing" {
    rescue_assets(api, origin, dedicated)
  }
  let external = []
  let route = page.route(
    "**/*",
    r => {
      if r.request().url().has_prefix(origin + "/") {
        r.continue_()
      } else {
        external.push(r.request().url())
        r.abort()
      }
    },
    on_error=e => external.push(e),
  )
  defer @async.protect_from_cancel(() => route.dispose())
  assert_eq(page.goto(origin).unwrap().status(), 200)
  idle_page(page)
  if kind is ("blank" | "middle") {
    media_scan(browser, page, origin, kind, state)
  }
  let install = dedicated && state is ("blank" | "incomplete")
  let repair = dedicated && state is ("recognized" | "damaged")
  async fn projection() -> Unit {
    idle_page(page)
    for key in ["uefi", "snp"] {
      assert_eq(page.locator("dd[data-state=" + key + "]").count(), 1)
    }
    assert_eq(page.locator("h1").get_attribute("data-state"), Some(state))
    assert_eq(page.locator("input,form,button").count() > 0, install || repair)
  }
  async fn layout(width : Int32) -> Unit {
    page.set_viewport_size(width~, height=768)
    assert_eq(
      page.evaluate(
        "document.documentElement.scrollWidth<=innerWidth && document.images[0].naturalWidth>0",
      ),
      true,
    )
  }
  projection()
  layout(390)
  let shots = option("SHOTS")
  if kind == "missing" {
    assert_eq(page.locator("html").get_attribute("lang"), Some("zh-CN"))
    assert_eq(page.locator("h1").text_content(), Some("未检测到系统盘"))
    if shots != "" {
      ignore(page.screenshot(path=shots + "zh-CN.png"))
    }
    page.locator("#language").click()
    page.wait_for_url(origin + "/en")
    projection()
    assert_eq(page.locator("html").get_attribute("lang"), Some("en"))
    assert_eq(
      page.locator("h1").text_content(),
      Some("No system disk detected"),
    )
  }
  layout(1024)
  if shots != "" && kind == "missing" {
    ignore(page.screenshot(path=shots + "en.png"))
  }
  assert_eq(external, [])
  assert_eq(api.post(origin + "/check").status(), 405)
  if kind == "large" {
    act("unchanged")
  }
  assert_eq(
    api.post(origin + "/install").status(),
    if install {
      403
    } else {
      405
    },
  )
  assert_eq(
    api.post(origin + "/repair").status(),
    if repair {
      403
    } else {
      405
    },
  )
  if install || repair {
    let target = origin + (if install { "/install" } else { "/repair" })
    for
      (url, source, status) in [
        (target, origin, 413),
        (target, origin + "/", 403),
        (target, origin.replace_all(old="http:", new="https:"), 403),
        (target + "?probe=1", origin, 405),
      ] {
      let r = api.post(url, data="x", headers={
        "Origin": source,
        "X-OpenLepus-Confirm": "0000000000000000",
        "Content-Type": "application/octet-stream",
      })
      assert_eq(r.status(), status)
    }
  }
  assert_eq(api.get(origin + "/missing").status(), 404)
}
