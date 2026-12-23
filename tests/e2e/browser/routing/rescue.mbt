///|
async fn rescue_page(browser : @pw.Browser) -> @pw.Page {
  let page = browser.new_page(
    viewport=Record(
      @pw.BrowserNewPageOptionViewportRecord::new(width=390, height=844),
    ),
  )
  ignore(
    page.add_init_script_full(
      Record(
        @pw.PageAddInitScriptArgScriptRecord::new(
          path=option("ROOT") +
            "/tests/e2e/browser/_build/js/debug/build/routing/probe/probe.js",
        ),
      ),
    ),
  )
  page
}

///|
async fn approve(page : @pw.Page, code : String) -> Unit {
  page.locator("#approval").fill(code)
  page.locator("#approve").check()
}

///|
async fn submit_image(page : @pw.Page, message : String) -> Unit {
  ignore(page.evaluate("window.watchUpload()"))
  page.locator("#install").click()
  finish_upload(page, 200, message)
}

///|
/// A background tab can stop delivering animation frames during the upload.
async fn finish_upload(
  page : @pw.Page,
  status : Int32,
  message : String,
) -> Unit {
  let response = @async.with_timeout(120000, () => {
    page.evaluate("window.finishUpload()")
  })
  assert_eq(response, [Json::number(status.to_double()), Json::string(message)])
}

///|
async fn upload_probe(browser : @pw.Browser) -> Unit {
  let page = rescue_page(browser)
  let message = "received\nverified\ninstalled\n"
  let invalid = "Invalid device model, signature or image."
  let mut errors = 0
  ignore(
    page.route(
      "**/*",
      route => {
        if route.request().http_method() == "POST" {
          @async.sleep(100)
          if route.request().url().has_suffix("/api/v1/update") {
            route.fulfill(status=422, body=invalid)
          } else {
            route.fulfill(status=200, body=message)
          }
        } else {
          route.fulfill(content_type="text/html", body="<title>Rescue</title>")
        }
      },
      on_error=_ => errors += 1,
    ),
  )
  ignore(page.goto("http://127.0.0.1/"))
  ignore(
    page.evaluate("window.requestAnimationFrame=()=>0; window.watchUpload()"),
  )
  assert_eq(page.evaluate("window.finishUpload()"), Json::null())
  for
    (path, status, expected) in [
      ("/install", 200, message),
      ("/api/v1/update", 422, invalid),
    ] {
    ignore(
      page.evaluate(
        (
          $|window.watchUpload();
          $|const request = new XMLHttpRequest();
          $|request.open("POST", "\{path}");
          $|request.send("fixture");
        ),
      ),
    )
    finish_upload(page, status, expected)
  }
  assert_eq(errors, 0)
}

///|
async fn retry_install(
  browser : @pw.Browser,
  origin : String,
  receipt : Bool,
  code : String,
) -> Unit {
  let page = rescue_page(browser)
  ignore(page.goto(origin + "/en"))
  page.locator("#check:enabled").click()
  page.locator("h1[data-state=blank]").wait_for()
  let other = rescue_page(browser)
  ignore(other.goto(origin))
  other.locator("h1[data-state=blank]").wait_for()
  async fn attempt(message : String) -> Unit {
    page.locator("#install:enabled").wait_for()
    page.locator("#bundle").set_input_files(file("factory.olup"))
    page.get_by_text("virt-a64 · factory").wait_for()
    approve(page, code)
    submit_image(page, message)
  }
  attempt("received\nupdate_failed\n")
  act("retry")
  for i, view in [page, other, other] {
    if i == 2 {
      ignore(view.reload())
    }
    view.locator("#activity[data-state=update_failed]").wait_for()
    assert_eq(
      view.locator("h1").get_attribute("data-state"),
      Some(if receipt { "incomplete" } else { "blank" }),
    )
    let title = if i == 0 {
      if receipt {
        "Incomplete installation"
      } else {
        "Blank system disk"
      }
    } else if receipt {
      "发现未完成的安装"
    } else {
      "空白系统盘"
    }
    assert_eq(view.locator("h1").text_content(), Some(title))
    assert_true(view.locator("#write-progress").is_hidden())
    view.locator("#install:enabled").wait_for()
  }
  attempt("received\nverified\ninstalled\n")
}

///|
async fn rescue(
  browser : @pw.Browser,
  scenario : String,
  origin : String,
) -> Unit {
  let code = control("code")
  if scenario is ("payload" | "receipt") {
    return retry_install(browser, origin, scenario == "payload", code)
  }
  let repair = scenario == "recover"
  let operation = if repair { "/repair" } else { "/install" }
  let page = rescue_page(browser)
  let mut errors = 0
  let mut external = 0
  let listener = page.on_page_error(_ => errors += 1)
  defer listener.dispose()
  ignore(
    page.route(
      "**/*",
      r => {
        if r.request().url().has_prefix(origin + "/") {
          r.continue_()
        } else {
          external += 1
          r.abort()
        }
      },
      on_error=_ => errors += 1,
    ),
  )
  ignore(page.goto(origin))
  page.locator("#activity[data-state=idle]").wait_for(state=Attached)
  if repair {
    page.locator("#install:enabled").wait_for()
  }
  act("idle")
  assert_eq(
    page.evaluate(
      "Promise.all(['/mark.webp','/transfer.js','/recovery.wasm'].map(async path=>{const r=await fetch(path);return r.ok&&(await r.arrayBuffer()).byteLength>0}))",
    ),
    [true, true, true],
  )
  act("close")
  if !repair {
    assert_eq(
      page.locator("h1").get_attribute("data-state"),
      Some("unverified"),
    )
    assert_eq(page.locator("#bundle").count(), 0)
    page.locator("#check").click()
    page.locator("h1[data-state=blank]").wait_for()
    assert_eq(page.url(), origin + "/")
  }
  assert_eq(
    page.locator("h1").get_attribute("data-state"),
    Some(if repair { "damaged" } else { "blank" }),
  )
  page.locator("#install:enabled").wait_for()
  assert_eq(
    page.evaluate(
      "(()=>{const rect=s=>document.querySelector(s).getBoundingClientRect();return rect('h1').left<=16 && rect('#approval').left===rect('h1').left && rect('#install').height>=44 && rect('#approval').height>=44})()",
    ),
    true,
  )
  assert_eq(
    page.evaluate("document.documentElement.scrollWidth<=innerWidth"),
    true,
  )
  let screenshots = @env.get_env_var("RESCUE_SCREENSHOTS").unwrap_or("") != ""
  if screenshots {
    ignore(
      page.screenshot(
        path=option("BUILD_DIR") + "/recovery-mobile.png",
        full_page=true,
      ),
    )
  }
  assert_eq(page.locator("#show-reset").count(), 0)
  async fn status(path : String) -> Int32 {
    let result = page.request().post(origin + path)
    defer @async.protect_from_cancel(() => result.dispose())
    result.status()
  }
  assert_eq(status(if repair { "/install" } else { "/repair" }), 405)
  assert_eq(status(operation), 403)
  let input = page.locator("#bundle")
  let submit = page.locator("#install")
  input.set_input_files(temp("bad.olst"))
  submit.click()
  page.get_by_text("请核对授权码和操作").wait_for()
  approve(page, code)
  submit.click()
  page.get_by_text("机型、签名或镜像内容不正确").wait_for()
  page.locator("#language").click()
  page.wait_for_url(origin + "/en")
  page.set_viewport_size(width=1024, height=768)
  page.locator("#install:enabled").wait_for()
  let wrong = if code == "0000000000000000" {
    "1111111111111111"
  } else {
    "0000000000000000"
  }
  let denied = page
    .request()
    .post(
      origin + operation,
      headers={
        "X-OpenLepus-Confirm": wrong,
        "Content-Type": "application/octet-stream",
        "Origin": origin,
      },
      data="0".repeat(2048),
    )
  assert_eq(denied.status(), 403)
  denied.dispose()
  let observer = rescue_page(browser)
  let mut loads = 0
  ignore(
    observer.route(
      origin + "/recovery.wasm",
      r => {
        loads += 1
        if loads == 1 {
          r.abort()
        } else {
          assert_true(observer.locator("#install").is_disabled())
          r.continue_()
        }
      },
      on_error=_ => errors += 1,
    ),
  )
  ignore(observer.goto(origin))
  observer.locator("#install:enabled").wait_for()
  assert_eq(loads, 2)
  observer.unroute(origin + "/recovery.wasm")
  let mut uploads = 0
  for view in [page, observer] {
    ignore(
      view.on_request(req => {
        if req.http_method() == "POST" && req.url() == origin + operation {
          uploads += 1
        }
      }),
    )
  }
  let draft = "[document.activeElement.id,scrollY,document.querySelector('#approval').value==='draft']"
  act("header")
  act("close")
  act("intact")
  page.set_viewport_size(width=1024, height=440)
  page.locator("#approval").fill("draft")
  page.locator("#language").focus()
  ignore(page.evaluate("scrollTo(0,24)"))
  act("write")
  observer.locator("#activity[data-state=writing]").wait_for(timeout=3000)
  ignore(observer.reload_full(timeout=3000))
  for
    (view, label) in [
      (page, "Writing system image · "),
      (observer, "正在写入系统镜像 · "),
    ] {
    view.locator("#activity[data-state=writing]").wait_for(timeout=3000)
    assert_true(view.locator("#write-progress").is_visible())
    assert_true(view.locator("#install").is_disabled())
    assert_true(view.locator("#bundle").is_disabled())
    let text = view.locator("#activity").inner_text()
    guard text.strip_prefix(label) is Some(progress) &&
      progress.strip_suffix("%") is Some(value) else {
      fail("missing device write progress")
    }
    ignore(@string.parse_int(value))
  }
  assert_eq(page.evaluate(draft), ["language", 24, true])
  assert_eq(status(operation), 503)
  assert_true(submit.is_disabled())
  act("close")
  for view in [page, observer] {
    view.locator("#activity[data-state=interrupted]").wait_for()
    assert_true(view.locator("#write-progress").is_hidden())
    view.locator("#install:enabled").wait_for()
    if !repair {
      view.locator("h1[data-state=incomplete]").wait_for()
    }
  }
  assert_eq(page.evaluate(draft), ["language", 24, true])
  assert_eq(uploads, 0)
  page.set_viewport_size(width=1024, height=768)
  act("first")
  if !repair {
    act("other")
    act("close")
    act("first")
  }
  input.set_input_files(temp("damaged.olup"))
  approve(page, code)
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      page
      .get_by_text("Invalid device model, signature or image.")
      .wait_for(timeout=120000)
    })
    submit_image(page, "received\nupdate_invalid\n")
  })
  act("damaged")
  ignore(page.reload())
  page.locator("#install:enabled").wait_for()
  input.set_input_files(temp("bad.olst"))
  approve(page, code)
  abort_once(page, operation)
  submit.click()
  page.get_by_text("Connection lost. Check the system version.").wait_for()
  page.locator("#approval").fill("")
  input.set_input_files(
    file(if repair { "test-2.olup" } else { "factory.olup" }),
  )
  page
  .get_by_text(
    if repair {
      "virt-a64 · test-2"
    } else {
      "virt-a64 · factory"
    },
  )
  .wait_for()
  assert_eq(uploads, 2)
  assert_eq(
    page.evaluate("document.documentElement.scrollWidth<=innerWidth"),
    true,
  )
  if screenshots {
    ignore(
      page.screenshot(
        path=option("BUILD_DIR") + "/recovery-desktop.png",
        full_page=true,
      ),
    )
  }
  approve(page, code)
  watch_writes(observer, "activity")
  @async.with_task_group(group => {
    if screenshots {
      group.spawn_bg(() => {
        observer.wait_for_function("window.deviceWrites.some(n=>n>=25)")
        ignore(
          observer.screenshot(
            path=option("BUILD_DIR") +
              "/recovery-" +
              (if repair { "repair" } else { "install" }) +
              "-live.png",
            full_page=true,
          ),
        )
      })
    }
    submit_image(
      page,
      if repair {
        "received\nverified\nrepaired\n"
      } else {
        "received\nverified\ninstalled\n"
      },
    )
  })
  page.get_by_text(if repair { "Repaired." } else { "Installed." }).wait_for()
  observer.locator("#activity[data-state=restarting]").wait_for()
  check_writes(observer)
  assert_eq(uploads, 3)
  assert_true(observer.locator("#install").is_disabled())
  assert_eq(
    page.evaluate("document.getElementById('upload-progress').value"),
    1,
  )
  assert_true(observer.locator("#write-progress").is_hidden())
  assert_eq(external, 0)
  assert_eq(errors, 0)
}
