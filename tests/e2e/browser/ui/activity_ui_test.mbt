///|
async test "a live operation follows its receipt and preserves a reader's place" {
  browser_slot.acquire()
  defer browser_slot.release()
  let browser = @pw.driver().chromium().launch(channel="chrome")
  defer @async.protect_from_cancel(() => browser.close())
  for lang in ["zh-CN", "en"] {
    run_case(() => {
      let en = lang == "en"
      let d = dashboard(browser, lang)
      defer @async.protect_from_cancel(() => d.close())
      let page = d.page
      page.set_viewport_size(width=320, height=740)
      let summary = page.locator("#diagnostics summary")
      let list = page.locator("#activity-rows")
      let status = page.locator("#activity-status")
      let steps = page.locator("#wired-steps")
      let field = page.locator("#set-lan")
      let manager = log_window("Manager")
      let network = log_window("Network")
      async fn send() -> Unit {
        d.history(
          @js.from_entries([
            ("manager", @js.any(manager)),
            ("network", @js.any(network)),
          ]),
        )
      }
      same(items(d.watches), items([]))
      summary.click()
      watch(d.watches, items([@js.any("1")]))
      send()
      status
      .filter(has_text=if en { "No matching" } else { "还没有" })
      .wait_for()
      page.locator("#wired-toggle").click()
      field.fill("10.42.0.2")
      let mut posts = 0
      let acknowledgment = if en {
        "Review the trial settings before saving."
      } else {
        "请核对试用设置，再确认保存。"
      }
      ignore(
        page.route(
          "**/api/v1/config",
          route => {
            posts += 1
            return respond(
              route,
              @js.from_entries([
                ("status", @js.any(202)),
                (
                  "headers",
                  @js.from_entries([
                    ("X-OpenLepus-Code", @js.any("switching")),
                    ("X-OpenLepus-Operation", @js.any(uuid(5))),
                  ]),
                ),
                ("body", @js.any(acknowledgment)),
              ]),
            )
          },
          on_error=e => d.errors.push(e),
        ),
      )
      let delayed = @aqueue.Queue(kind=Unbounded)
      ignore(
        page.route("**/api/v1/config", route => delayed.put(route), times=1, on_error=e => {
          d.errors.push(e)
        }),
      )
      page.locator("#apply").click()
      let old = delayed.get()
      page.locator("#apply").click()
      field.fill("10.42.0.3")
      manager["entries"] = items([
        @js.any(activity(1, "Checking")),
        @js.any(activity(2, "Accepted")),
      ])
      network["entries"] = items([
        @js.any(activity(1, "Applying", operation=uuid(5), time=2)),
      ])
      send()
      steps
      .filter(has_text=if en { "Applying changes" } else { "正在应用" })
      .wait_for()
      let first = steps.inner_text()
      matches(first, if en { "accepted" } else { "已接受" })
      assert_true(
        first.find(if en { "accepted" } else { "已接受" }).unwrap() <
        first.find(if en { "Applying" } else { "正在应用" }).unwrap(),
      )
      let mut finished = false
      ignore(
        page.on_request_finished(request => {
          if physical_equal(request, old.request()) {
            finished = true
          }
        }),
      )
      respond(
        old,
        @js.from_entries([
          ("status", @js.any(409)),
          (
            "headers",
            @js.from_entries([
              ("X-OpenLepus-Code", @js.any("busy")),
              ("X-OpenLepus-Operation", @js.any(uuid(6))),
            ]),
          ),
          ("body", @js.any("late rejection")),
        ]),
      )
      until(() => finished)
      ignore(
        manager["entries"]._call("push", [
          @js.any(activity(3, "Rejected", operation=uuid(6))),
        ]),
      )
      ignore(
        network["entries"]._call("push", [
          @js.any(activity(2, "TrialActive", operation=uuid(5), time=3)),
        ]),
      )
      send()
      send()
      steps
      .filter(has_text=if en { "Trial active" } else { "试用已生效" })
      .wait_for()
      excludes(
        steps.inner_text(),
        "rejected|被拒绝|Device activity|设备操作",
      )
      same(page.locator("#result").text_content().unwrap_or(""), acknowledgment)
      same(list.locator("li").count(), 5)
      same(field.input_value(), "10.42.0.3")
      assert_true(
        @js.any(
          field.evaluate_full(
            Function(element_probe),
            arg=@pw.JsValue::from_string("focused"),
          ),
        ).cast(),
      )
      ignore(
        network["entries"]._call("push", [
          @js.any(activity(3, "Confirmed", operation=uuid(7), time=4)),
        ]),
      )
      send()
      steps
      .filter(
        has_text=if en { "Confirmed and saved" } else { "已确认并保存" },
      )
      .wait_for()
      matches(
        steps.inner_text(),
        if en {
          "Device activity"
        } else {
          "设备操作"
        },
      )
      excludes(steps.inner_text(), "awaiting confirmation|等待确认")
      assert_true(
        @js.any(
          field.evaluate_full(
            Function(element_probe),
            arg=@pw.JsValue::from_string("focused"),
          ),
        ).cast(),
      )
      network["entries"] = items(
        Array::makei(32, i => {
          activity(i + 1, "SaveFailed", operation=uuid(7), time=i + 10)
        }),
      )
      send()
      list.locator("li").nth(34).wait_for(state=Attached)
      let position : Int32 = @js.any(
        list.evaluate_full(
          Function(element_probe),
          arg=@pw.JsValue::from_string("scrollActivity"),
        ),
      ).cast()
      assert_true(position > 0)
      network["evicted"] = @js.any(1)
      ignore(network["entries"]._call("shift", []))
      ignore(
        network["entries"]._call("push", [
          @js.any(activity(33, "Confirmed", operation=uuid(7), time=42)),
        ]),
      )
      send()
      let more = page.locator("#activity-more")
      more.filter(has_text="(1)").wait_for()
      same(
        @js.any(
          list.evaluate_full(
            Function(element_probe),
            arg=@pw.JsValue::from_string("scrollTop"),
          ),
        ),
        position,
      )
      status.filter(has_text=if en { "missing" } else { "缺失" }).wait_for()
      more.click()
      same(
        @js.any(
          list.evaluate_full(
            Function(element_probe),
            arg=@pw.JsValue::from_string("scrollTop"),
          ),
        ),
        0,
      )
      matches(
        list.locator("li").first().inner_text(),
        if en {
          "Confirmed and saved"
        } else {
          "已确认并保存"
        },
      )
      ignore(
        @js.any(
          list.evaluate_full(
            Function(element_probe),
            arg=@pw.JsValue::from_string("scrollHistory"),
          ),
        ),
      )
      d.history(@js.from_entries([("manager", @js.any(manager))]))
      status
      .filter(has_text=if en { "out of date" } else { "暂未更新" })
      .wait_for()
      ignore(
        @js.object_assign(
          @js.object_assign(network, log_window("Network")),
          @js.from_entries([("generation", @js.any(uuid(8)))]),
        ),
      )
      send()
      status
      .filter(has_text=if en { "New activity" } else { "新会话" })
      .wait_for()
      same(list.locator("li").count(), 3)
      same(
        @js.any(
          list.evaluate_full(
            Function(element_probe),
            arg=@pw.JsValue::from_string("scrollTop"),
          ),
        ),
        0,
      )
      d.interrupt()
      page.locator("#status[data-state=stale]").wait_for(state=Attached)
      d.history(@js.null())
      status
      .filter(has_text=if en { "unavailable" } else { "无法读取" })
      .wait_for()
      send()
      status
      .filter(has_not_text=if en { "unavailable" } else { "无法读取" })
      .wait_for()
      assert_true(page.locator("#apply").is_disabled())
      d.reconnect()
      summary.click()
      same(
        items(d.watches),
        items([@js.any("1")]),
        msg="a second open view shares the watch",
      )
      page.locator("#wired-toggle").click()
      watch(d.watches, items([@js.any("1"), @js.null()]))
      summary.click()
      watch(d.watches, items([@js.any("1"), @js.null(), @js.any("2")]))
      d.history(@js.from_entries([("network", @js.any(network))]), watch="1")
      d.history(
        @js.from_entries([
          (
            "manager",
            @js.object_assign(
              @js.object_assign(@js.new_object(), log_window("Manager")),
              @js.from_entries([("boot", @js.any(uuid(9)))]),
            ),
          ),
          (
            "network",
            @js.object_assign(
              @js.object_assign(@js.new_object(), log_window("Network")),
              @js.from_entries([("boot", @js.any(uuid(9)))]),
            ),
          ),
        ]),
      )
      status
      .filter(has_text=if en { "No matching" } else { "还没有" })
      .wait_for()
      same(list.locator("li").count(), 0)
      same(posts, 1)
      page.locator("#update-toggle").click()
      manager["entries"] = items([
        @js.object_assign(
          @js.object_assign(@js.new_object(), activity(1, "Confirmed")),
          @js.from_entries([("subject", @js.any("SystemConfirm"))]),
        ),
      ])
      network["entries"] = items([])
      send()
      let update = page.locator("#update-steps")
      update
      .filter(
        has_text=if en { "Confirmed and saved" } else { "已确认并保存" },
      )
      .wait_for()
      let upload = @aqueue.Queue(kind=Unbounded)
      ignore(
        page.route("**/api/v1/update", route => upload.put(route), on_error=e => {
          d.errors.push(e)
        }),
      )
      page
      .locator("#bundle")
      .set_input_files_full(
        Record(
          @pw.LocatorSetInputFilesArgFilesRecord::new(
            name="synthetic.bin",
            mime_type="application/octet-stream",
            buffer=Bytes::make(64, 0),
          ),
        ),
      )
      page.locator("#install").click()
      let route = upload.get()
      let received = @js.object_assign(
        @js.object_assign(
          @js.new_object(),
          activity(2, "Receiving", operation=uuid(11)),
        ),
        @js.from_entries([("subject", @js.any("Update"))]),
      )
      ignore(manager["entries"]._call("push", [@js.any(received)]))
      send()
      update
      .filter(
        has_text=if en { "Sending request" } else { "正在提交请求" },
      )
      .wait_for()
      excludes(update.inner_text(), "Confirmed and saved|已确认并保存")
      ignore(
        manager["entries"]._call("push", [
          @js.object_assign(
            @js.object_assign(
              @js.new_object(),
              activity(3, "Rejected", operation=uuid(11)),
            ),
            @js.from_entries([("subject", @js.any("Update"))]),
          ),
        ]),
      )
      send()
      respond(
        route,
        @js.from_entries([
          ("status", @js.any(422)),
          (
            "headers",
            @js.from_entries([
              ("X-OpenLepus-Code", @js.any("update_invalid")),
              ("X-OpenLepus-Operation", @js.any(uuid(11))),
            ]),
          ),
          ("body", @js.any("invalid")),
        ]),
      )
      update
      .filter(has_text=if en { "Request rejected" } else { "请求被拒绝" })
      .wait_for()
      excludes(update.inner_text(), "Confirmed and saved|已确认并保存")
      ignore(inspect_page(page, "rtl"))
      manager["entries"] = items([
        @js.any(manager["entries"]._get_by_index(0)),
        @js.any(activity(2, "Accepted")),
      ])
      send()
      list.locator("li").first().wait_for()
      page.locator("#activity-network").click()
      same(list.locator("li").count(), 1)
      page.locator("#activity-system").click()
      same(
        page
        .locator("#activity-system")
        .get_attribute("aria-pressed")
        .unwrap_or(""),
        "true",
      )
      same(list.locator("li").count(), 1)
      assert_true(inspect_page(page, "fits").cast())
    })
  }
  for lang in ["zh-CN", "en"] {
    run_case(() => {
      let d = dashboard(browser, lang)
      defer @async.protect_from_cancel(() => d.close())
      let page = d.page
      let summary = page.locator("#diagnostics summary")
      let bar = page.locator("#write-progress")
      fn writing(percent : Int32) -> @js.Any {
        items([
          @js.any("Writing"),
          @js.from_entries([("percent", @js.any(percent))]),
        ])
      }
      async fn expect_write(percent : Int32) -> Unit {
        let label = if lang == "en" {
          "Writing system image"
        } else {
          "正在写入系统镜像"
        }
        page
        .locator("#maintenance")
        .filter(has_text=label + " · " + percent.to_string() + "%")
        .wait_for()
        assert_true(bar.is_visible())
        same(
          @js.any(
            bar.evaluate_full(
              Function(element_probe),
              arg=@pw.JsValue::from_string("value"),
            ),
          ),
          percent.to_double() / 100.0,
        )
      }
      summary.click()
      watch(d.watches, items([@js.any("1")]))
      d.push(
        changes=@js.from_entries([("system.maintenance", @js.any(writing(35)))]),
      )
      expect_write(35)
      let updated = page.locator("#updated").text_content().unwrap_or("")
      d.interrupt()
      page.locator("#status[data-state=stale]").wait_for()
      assert_true(bar.is_hidden())
      d.progress(writing(45))
      expect_write(45)
      d.interrupt()
      d.history(@js.from_entries([("network", @js.any(log_window("Network")))]))
      page
      .locator("#activity-status")
      .filter(has_text=if lang == "en" { "No matching" } else { "还没有" })
      .wait_for()
      expect_write(45)
      same(page.locator("#updated").text_content().unwrap_or(""), updated)
      same(
        page.locator("#status").get_attribute("data-state").unwrap_or(""),
        "stale",
      )
      assert_true(page.locator("#apply").is_disabled())
      summary.click()
      watch(d.watches, items([@js.any("1"), @js.null()]))
      assert_true(bar.is_hidden())
      summary.click()
      watch(d.watches, items([@js.any("1"), @js.null(), @js.any("2")]))
      d.progress(writing(50), watch="1")
      d.history(
        @js.from_entries([
          (
            "network",
            @js.object_assign(
              @js.object_assign(@js.new_object(), log_window("Network")),
              @js.from_entries([
                ("entries", items([@js.any(activity(1, "Applying"))])),
              ]),
            ),
          ),
        ]),
      )
      page.locator("#activity-rows li").first().wait_for()
      assert_true(bar.is_hidden())
      d.progress(writing(55))
      expect_write(55)
      d.progress(@js.any("Idle"))
      bar.wait_for(state=Hidden)
      assert_true(page.locator("#apply").is_disabled())
      d.progress(writing(60))
      expect_write(60)
      d.close_history()
      watch(
        d.watches,
        items([@js.any("1"), @js.null(), @js.any("2"), @js.any("2")]),
      )
      page.locator("#status[data-state=fresh]").wait_for()
      expect_write(35)
    })
  }
  for lang in ["zh-CN", "en"] {
    run_case(() => {
      let d = dashboard(browser, lang)
      defer @async.protect_from_cancel(() => d.close())
      let page = d.page
      let network = d.network
      let summary = page.locator("#diagnostics summary")
      summary.click()
      watch(d.watches, items([@js.any("1")]))
      d.close_history(status=400, code="other")
      watch(d.watches, items([@js.any("1"), @js.any("1"), @js.any("1")]))
      d.close_history(status=503, code="invalid_selection")
      watch(d.watches, items(Array::make(5, @js.any("1"))))
      network["lan"]["address"] = @js.any("10.42.0.9/24")
      d.close_history(status=400, code="invalid_selection")
      page.locator("#lan-ip").filter(has_text="10.42.0.9/24").wait_for()
      page.locator("#status[data-state=fresh]").wait_for()
      summary.click()
      summary.click()
      page
      .locator("#activity-status")
      .filter(
        has_text=if lang == "en" {
          "Activity unavailable"
        } else {
          "暂时无法读取记录"
        },
      )
      .wait_for()
      assert_true(page.locator("#apply").is_enabled())
      network["lan"]["address"] = @js.any("10.42.0.10/24")
      d.push()
      page.locator("#lan-ip").filter(has_text="10.42.0.10/24").wait_for()
      same(items(d.watches), items(Array::make(6, @js.any("1"))))
      ignore(page.reload())
      page.locator("#status[data-state=fresh]").wait_for()
      page.locator("#wired-toggle").click()
      watch(d.watches, items(Array::make(7, @js.any("1"))))
      d.history(
        @js.from_entries([
          (
            "network",
            @js.object_assign(
              @js.object_assign(@js.new_object(), log_window("Network")),
              @js.from_entries([
                ("entries", items([@js.any(activity(1, "Applying"))])),
              ]),
            ),
          ),
        ]),
      )
      page
      .locator("#wired-steps")
      .filter(
        has_text=if lang == "en" { "Applying changes" } else { "正在应用" },
      )
      .wait_for()
    })
  }
}

///|
fn uuid(n : Int32) -> String {
  let s = n.to_string()
  "01234567-1234-4567-89ab-" + "0".repeat(12 - s.length()) + s
}

///|
fn log_window(writer : String) -> @js.Any {
  let data = @js.json_parse(
    (
      #|{"evicted":0,"dropped":0,"failures":0,"stale":false,"entries":[]}
    ),
  )
  data["writer"] = @js.any(writer)
  data["boot"] = @js.any(uuid(1))
  data["generation"] = @js.any(uuid(2))
  data
}

///|
fn activity(
  seq : Int32,
  kind : String,
  operation~ : String = uuid(5),
  time? : Int32,
) -> @js.Any {
  let stamp = @js.any(time.unwrap_or(seq).to_string())
  @js.from_entries([
    ("seq", @js.any(seq)),
    ("first", stamp),
    ("last", stamp),
    ("count", @js.any(1)),
    ("kind", @js.any(kind)),
    ("subject", @js.any("Wired")),
    ("operation", @js.any(operation)),
  ])
}

///|
async fn watch(watches : Array[@js.Any], expected : @js.Any) -> Unit {
  let count : Int32 = expected["length"].cast()
  until(() => watches.length() >= count)
  same(items(watches), expected)
}
