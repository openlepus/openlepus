///|
fn option(key : String) -> String {
  @env.get_env_var("OPENLEPUS_" + key).unwrap_or("")
}

///|
fn file(name : String) -> String {
  option("IMAGES") + "/" + name
}

///|
fn temp(name : String) -> String {
  option("TEMP") + "/" + name
}

///|
async fn act(name : String) -> Unit {
  ignore(control(name))
}

///|
async fn firmware(lab : Lab, scenario : String, port : String) -> Unit {
  if scenario is ("transition" | "write-gate") {
    return installed_console(lab, scenario == "transition")
  }
  if scenario.has_prefix("setup-") {
    return first_setup(lab, scenario == "setup-en-US")
  }
  if scenario is ("install" | "recover" | "payload" | "receipt") {
    return rescue(lab.browser, scenario, "http://127.0.0.1:" + port)
  }
  let reference = option("LAB_REFERENCE") == "1"
  let links = scenario is ("ports" | "links")
  let page = lab.admin(
    radio=reference || option("INSTALLED_UPGRADE") == "1",
    check=links || scenario == "rescue",
  )
  if links {
    act("connected")
    page.locator("#wan-link[data-state=up]").wait_for()
    assert_eq(page.locator("#wan-ip").text_content(), Some("192.0.2.2/24"))
    assert_eq(page.locator("#lan-ip").text_content(), Some("10.42.0.1/24"))
    page.locator("#leases", has_text="openlepus-client").wait_for()
    assert_true(page.locator("#leases").inner_text().contains("10.42.0."))
  }
  match scenario {
    "ports" => {
      act("disconnect")
      page.locator("#wired-toggle").click()
      page.locator("#set-dhcp").check()
      page.locator("#apply:enabled").click()
      act("pending")
      page.locator("#confirm:enabled").click()
      act("commit")
      let ip = page.locator("#wan-ip", has_text="192.0.2.40/24")
      ip.wait_for(timeout=45000)
      act("renewed")
      page.locator("#update-toggle").click()
      page.locator("#show-restart:enabled").click()
      reboot(page, "#do-restart")
      ip.wait_for(timeout=45000)
    }
    "reset" => {
      if reference {
        page.locator("#wifi-name", has_text="Before-Reset").wait_for()
      }
      assert_eq(page.locator("#set-last").input_value(), "10.42.0.149")
      page.locator("#update-toggle").click()
      page.locator("#show-reset").click()
      page.locator("#do-reset").click()
      page.locator("#update-result", has_text="请输入 RESET").wait_for()
      page.locator("#reset-text").fill("RESET")
      if reference {
        page.locator("#do-reset").click()
      } else {
        begin_reboot(page, "#do-reset")
      }
      act("reset")
      if reference {
        page.locator("#wifi-name", has_text="OpenLepus-Lab").wait_for()
      } else {
        // The reset checkpoint observes slot selection, reset completion
        // and routing readiness. Allow the client to renew its lease before
        // timing the original page's automatic reconnection.
        act("relay")
        errdefer lab.readers.last().unwrap().1.report(
          "factory reset reconnect", false,
        )
        page.locator("#status[data-state=fresh]").wait_for(timeout=60000)
        page.wait_for_probe("fieldMatches", args=["set-last", "10.42.0.150"])
      }
      assert_eq(page.locator("#set-last").input_value(), "10.42.0.150")
      assert_eq(
        page.locator("#release").text_content(),
        Some("factory · A · 已确认"),
      )
    }
    "rescue" => {
      page.locator("#update-toggle").click()
      page.locator("#show-restart:enabled").click()
      page.locator("#do-restart").click()
    }
    "confirm-repair" => {
      release_version(page, "test-2 · B · 试用中")
      if !page.locator("#accept").is_visible() {
        page.locator("#update-toggle").click()
      }
      confirm_slot(page)
    }
    "links" | "repair" =>
      if scenario == "repair" || option("UPDATE") != "" {
        lab.update(page, scenario == "repair")
      }
    _ => fail("unknown firmware scenario")
  }
}

///|
async fn begin_reboot(page : @pw.Page, selector : String) -> Unit {
  @async.with_task_group(group => {
    group.spawn_bg(() => page.locator("#status[data-state=stale]").wait_for())
    page.locator(selector).click()
  })
}

///|
async fn reboot(page : @pw.Page, selector : String) -> Unit {
  begin_reboot(page, selector)
  page.locator("#status[data-state=fresh]").wait_for(timeout=60000)
}

///|
async fn abort_once(page : @pw.Page, path : String) -> Unit {
  ignore(
    page.route("**" + path, r => r.abort(), times=1, on_error=message => {
      println(message)
    }),
  )
}

///|
/// Signed images can take longer than ordinary configuration writes.
async fn update_response(page : @pw.Page, button : @pw.Locator) -> @pw.Response {
  let mut reply = None
  let sub = page.on_response(r => {
    if r.url().has_suffix("/api/v1/update") &&
      r.request().http_method() == "POST" {
      reply = Some(r)
    }
  })
  defer sub.dispose()
  @async.with_timeout(120000, () => {
    button.click()
    while reply is None {
      @async.sleep(30)
    }
  })
  reply.unwrap()
}

///|
async fn upload(
  page : @pw.Page,
  path : String,
  english~ : Bool = false,
) -> Int32 {
  page.locator("#bundle:enabled").wait_for(state=Attached)
  page.locator("#bundle").set_input_files(path)
  if path.has_suffix(".olup") {
    page.locator("#image-info", has_text="virt-a64 · test-2").wait_for()
  }
  ignore(page.call_probe("watchUpload"))
  let response = update_response(page, page.locator("#install"))
  if response.status() == 422 {
    let message = if english {
      "Package verification failed. Check the model and file."
    } else {
      "安装包校验失败，请核对机型和文件"
    }
    assert_eq(
      response.headers().get("x-openlepus-code"),
      Some("update_invalid"),
    )
    finish_upload(page, 422, message)
    page.locator("#update-result", has_text=message).wait_for()
  }
  response.status()
}

///|
async fn watch_writes(page : @pw.Page, id : String) -> Unit {
  ignore(page.call_probe("watchWrites", args=[Json::string(id)]))
}

///|
async fn check_writes(page : @pw.Page) -> Unit {
  page.wait_for_probe("wroteAtLeast", args=[75], timeout=5000)
  let steps : Array[Int32] = @json.from_json(page.read_global("deviceWrites"))
  let mut prev = 0
  for n in steps {
    assert_true(n >= prev && n <= 100 && n % 5 == 0)
    prev = n
  }
  assert_true(steps.any(n => n > 0 && n < 100))
}

///|
async fn Lab::interrupt(
  self : Lab,
  page : @pw.Page,
  en : @pw.Page,
  direct : Bool,
  repair : Bool,
) -> Unit {
  let native_device = option("LAB_REFERENCE") != "1"

  let previous = if native_device {
    page.call_probe("serviceReview", args=["restart"])
  } else {
    Json::null()
  }
  let service = @js.json_parse(previous.stringify())
  if native_device {
    assert_true(number(service["lan-dnsd"]) > 0L)
  }
  async fn restart() -> Int32 {
    let body = @js.from_entries([
      ("owner", service["owner"]),
      ("target", @js.any("lan-dnsd")),
      ("epoch", service["lan-dnsd"]),
    ])
    guard request(page, "service/restart", body) is [status, ..] else {
      fail("invalid service response")
    }
    @json.from_json(status)
  }
  if direct {
    act("reject-header")
    page.locator("#bundle:enabled").wait_for(state=Attached)
    ignore(page.call_probe("holdPreview"))
    page.locator("#bundle").set_input_files(file("test-2.olup"))
    page.wait_for_probe("previewHeld")
    assert_eq(page.locator("#image-info").text_content(), Some(""))
  }
  act("partial")
  if direct {
    page.locator("#maintenance", has_text="正在写入系统镜像").wait_for()
    en.locator("#maintenance", has_text="Writing system image").wait_for()
    assert_true(page.locator("#bundle").is_disabled())
    ignore(page.call_probe("finishPreview"))
    page
    .locator("#image-info", has_text="virt-a64 · test-2")
    .wait_for(timeout=3000)
    let net = self.reload(en)
    en.locator("#maintenance", has_text="Writing system image").wait_for()
    for view in [page, en] {
      assert_true(view.locator("#write-progress").is_visible())
      for
        id in [
          "apply", "wifi-apply", "install", "bundle", "show-reset", "do-reset", "show-restart",
          "do-restart",
        ] {
        assert_true(view.locator("#" + id).is_disabled(), msg=id)
      }
    }
    self.localized(
      en,
      "restart",
      @js.from_entries([("restart", net["boot_session"])]),
      409,
      "busy",
      "en",
      "Another operation is in progress.",
    )
  } else {
    page
    .locator("#maintenance", has_text="设备正在接收镜像")
    .wait_for(timeout=60000)
  }
  if native_device {
    assert_eq(restart(), 409)
    assert_eq(page.call_probe("serviceReview", args=["restart"]), previous)
  }
  if direct {
    assert_eq(page.call_probe("invalidUpdate"), 409)
  }
  act("cut")
  if direct {
    for view in [page, en] {
      view.locator("#install:enabled").wait_for(state=Attached)
      assert_eq(view.locator("#maintenance").text_content(), Some(""))
      assert_true(view.locator("#apply").is_enabled())
    }
  } else {
    page.locator("#bundle:enabled").wait_for(state=Attached, timeout=60000)
  }
  if native_device {
    if repair {
      assert_eq(restart(), 409)
      assert_eq(page.call_probe("serviceReview", args=["restart"]), previous)
    } else {
      @async.with_timeout(10000, () => {
        let mut code = restart()
        while code == 409 {
          @async.sleep(100)
          code = restart()
        }
        assert_eq(code, 202)
      })
    }
  }
  if direct {
    assert_eq(upload(page, temp("invalid.olst")), 422)
    act("reject-block")
  }
}

///|
async fn Lab::update(self : Lab, page : @pw.Page, repair : Bool) -> Unit {
  let direct = option("DIRECT_EFI") != ""
  let install = option("BROWSER_INSTALL") != ""
  let upgrade = option("INSTALLED_UPGRADE") == "1"
  let forms = !repair && !install
  release_version(
    page,
    if repair {
      "factory · R · 恢复模式"
    } else {
      "factory · A · 已确认"
    },
  )
  let en = self.second(page)
  en.locator("#update-toggle").click()
  en
  .locator("#release", has_text=if repair { "Recovery" } else { "Confirmed" })
  .wait_for()
  if forms {
    en.locator("#show-reset").click()
    en.locator("#do-reset").click()
    en.locator("#update-result", has_text="Enter RESET to confirm.").wait_for()
    self.localized(
      en,
      "reset",
      @js.any("reset"),
      422,
      "reset_token",
      "en",
      "Enter RESET to confirm.",
    )
    self.localized(
      page,
      "reset",
      @js.any("reset"),
      422,
      "reset_token",
      "zh-CN",
      "请输入 RESET 确认",
    )
    en.locator("#cancel-reset").click()
  }
  @runner.check_width(en)
  page.set_viewport_size(width=390, height=844)
  page.locator("#update-toggle").click()
  @runner.check_width(page)
  page.set_viewport_size(width=1280, height=800)
  if direct {
    page.locator("#bundle").set_input_files(file("test-2.olup"))
    page.locator("#image-info", has_text="virt-a64 · test-2").wait_for()
  }
  let lost = "连接中断，请检查系统版本"
  if install {
    abort_once(page, "/api/v1/update")
    page.locator("#bundle").set_input_files(temp("interrupted.olst"))
    page.locator("#install").click()
    page.get_by_text(lost).wait_for()
    page.locator("#install:enabled").wait_for()
  }
  if forms {
    assert_eq(upload(page, temp("bad.olst")), 422)
    assert_eq(upload(en, temp("bad.olst"), english=true), 422)
    assert_eq(en.locator("#filename").text_content(), Some("bad.olst"))
    assert_eq(upload(page, temp("invalid.olst")), 422)
  }
  if !upgrade && (direct || option("LAB_REFERENCE") != "1") {
    self.interrupt(page, en, direct, repair)
  }
  en.close()
  if !upgrade {
    watch_writes(page, "maintenance")
  }
  assert_eq(
    upload(page, file(if direct { "test-2.olup" } else { "test-2.olst" })),
    202,
  )
  if !upgrade {
    check_writes(page)
  }
  act("trial")
  release_version(page, "test-2 · B · 试用中")
  if upgrade {
    ignore(page.reload())
    page.locator("#status[data-state=fresh]").wait_for(timeout=60000)
    release_version(page, "test-2 · B · 试用中")
  }
  act("relay")
  page.locator("#status[data-state=fresh]").wait_for()
  assert_true(page.locator("#update-review").is_visible())
  for id in ["apply", "wifi-apply", "install", "show-reset", "show-restart"] {
    assert_true(page.locator("#" + id).is_disabled())
  }
  assert_eq(page.call_probe("blockedConfig"), 409)
  if forms {
    abort_once(page, "/api/v1/update/confirm")
    page.locator("#accept").click()
    page.locator("#update-result", has_text=lost).wait_for()
    assert_true(page.locator("#update-review").is_visible())
    assert_true(page.locator("#show-restart").is_disabled())
  }
  confirm_slot(page)
}

///|
async fn release_version(page : @pw.Page, label : String) -> Unit {
  page.wait_for_probe(
    "releaseMatches",
    args=[Json::string(label)],
    timeout=60000,
  )
}

///|
async fn confirm_slot(page : @pw.Page) -> Unit {
  ignore(post(page, page.locator("#accept"), "/api/v1/update/confirm"))
  release_version(page, "test-2 · B · 已确认")
  page.locator("#show-restart:enabled").click()
  reboot(page, "#do-restart")
  act("confirmed")
  page.locator("#restart-result[data-state=observed]").wait_for()
  release_version(page, "test-2 · B · 已确认")
  act("relay")
  page.locator("#status[data-state=fresh]").wait_for()
  assert_eq(page.reload().unwrap().status(), 200)
  release_version(page, "test-2 · B · 已确认")
}
