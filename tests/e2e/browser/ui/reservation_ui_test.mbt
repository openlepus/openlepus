///|
async test "DHCP reservations use the wired trial, preserve drafts and distinguish missing evidence" {
  browser_slot.acquire()
  defer browser_slot.release()
  let browser = @pw.driver().chromium().launch(channel="chrome")
  defer @async.protect_from_cancel(() => browser.close())
  for lang in ["zh-CN", "en"] {
    run_case(() => {
      let d = dashboard(browser, lang)
      defer @async.protect_from_cancel(() => d.close())
      let page = d.page
      let network = d.network
      let en = lang == "en"
      let add = page.locator("#reservations > button")
      let mac = page.locator(
        "#reservation-list > li:nth-child(1) label:first-child input",
      )
      let ip = page.locator(
        "#reservation-list > li:nth-child(1) label:nth-child(2) input",
      )
      let apply = page.locator("#apply")
      let result = page.locator("#result")
      let list = page.locator("#reservation-list")
      let storage = page.locator("#dhcp-status > span:nth-child(2)")
      let summary = page.locator("#dhcp-status > span:first-child")
      async fn validation(zh : String, english : String) -> Unit {
        apply.click()
        same(result.text_content().unwrap_or(""), if en { english } else { zh })
      }
      page.locator("#wired-toggle").click()
      let automatic = page.locator("#set-dhcp")
      for _ in 0..<2 {
        automatic.click()
        let hide_manual = automatic.is_checked()
        for id in ["set-wan", "set-wan-prefix", "set-gateway", "set-resolver"] {
          assert_true(page.locator("#" + id).is_visible() != hide_manual)
        }
        assert_true(page.locator("#set-lan").is_visible())
      }
      assert_true(page.locator("#dhcp-status").is_hidden())
      assert_true(add.is_hidden())
      for
        (state, zh, english) in [
          (
            "Loading", "正在读取已保存的租约", "Loading saved leases…",
          ),
          ("ReadOnly", "租约存储为只读", "Lease storage is read-only."),
          (
            "Invalid", "已保存的租约无效", "Saved lease data is invalid.",
          ),
          ("Failed", "租约存储故障", "Lease storage failed."),
        ] {
        network["dhcp"] = @js.from_entries([("storage", @js.any(state))])
        d.push()
        storage.filter(has_text=if en { english } else { zh }).wait_for()
        same(
          summary.text_content().unwrap_or(""),
          if en {
            "DHCP pool usage unknown"
          } else {
            "地址池用量未知"
          },
        )
        assert_true(add.is_disabled())
        assert_true(apply.is_enabled())
      }
      network["dhcp"] = @js.from_entries([
        ("storage", @js.any("Ready")),
        ("pool", @js.any(pool)),
      ])
      d.push()
      storage
      .filter(
        has_text=if en { "Lease storage ready" } else { "租约存储正常" },
      )
      .wait_for()
      matches(
        summary.text_content().unwrap_or(""),
        if en {
          "43 of 51 available.*Leased 4.*Offered 1.*Conflicts 2.*Held 1"
        } else {
          "可用 43 \\/ 51.*已租用 4.*待确认 1.*冲突 2.*暂留 1"
        },
      )
      page
      .locator("#dhcp-status > span:nth-child(3)")
      .filter(has_text=if en { "temporarily blocked" } else { "地址冲突" })
      .wait_for()
      add.click()
      assert_true(
        @js.any(
          mac.call_probe(
            "inspectElement",
            arg=@pw.JsValue::from_string("focused"),
          ),
        ).cast(),
      )
      for
        (input, label) in [
          (mac, if en { "MAC address" } else { "MAC 地址" }),
          (ip, if en { "Reserved IP address" } else { "预留 IP 地址" }),
        ] {
        assert_true(
          input.get_attribute("aria-label").unwrap_or("").has_prefix(label),
        )
        same(input.get_attribute("dir").unwrap_or(""), "ltr")
      }
      for width in [320, 390, 800, 1280] {
        page.set_viewport_size(width~, height=844)
        for color_scheme in ["dark", "light"] {
          page.emulate_media(color_scheme=theme_of(color_scheme))
          assert_true(inspect_page(page, "fits").cast())
          assert_true(add.bounding_box().unwrap().height() >= 44)
          assert_true(mac.bounding_box().unwrap().height() >= 44)
        }
      }
      page.set_viewport_size(width=320, height=844)
      mac.fill("ff:ff:ff:ff:ff:ff")
      ip.fill(peer["address"].to_string())
      validation(
        "请输入有效的设备 MAC 地址和地址池内的 IP 地址。", "Enter a valid device MAC address and an IP address in the DHCP pool.",
      )
      mac.fill(peer["mac"].to_string().to_upper())
      ip.fill("10.42.0.99")
      validation(
        "请输入有效的设备 MAC 地址和地址池内的 IP 地址。", "Enter a valid device MAC address and an IP address in the DHCP pool.",
      )
      ip.fill(peer["address"].to_string())
      add.click()
      page
      .locator("#reservation-list > li:nth-child(2) label:first-child input")
      .fill(peer["mac"].to_string())
      page
      .locator("#reservation-list > li:nth-child(2) label:nth-child(2) input")
      .fill("10.42.0.121")
      validation(
        "每条预留的 MAC 地址和 IP 地址都必须唯一。", "Use a different MAC address and IP address for each reservation.",
      )
      page
      .locator("#reservation-list > li:nth-child(2) label:first-child input")
      .fill("02:00:00:00:00:ac")
      page
      .locator("#reservation-list > li:nth-child(2) label:nth-child(2) input")
      .fill(peer["address"].to_string())
      validation(
        "每条预留的 MAC 地址和 IP 地址都必须唯一。", "Use a different MAC address and IP address for each reservation.",
      )
      page
      .get_by_role(
        Button,
        name=if en {
          "Remove, reservation 2"
        } else {
          "删除，第 2 条地址预留"
        },
      )
      .click()
      same(mac.input_value(), peer["mac"].to_string().to_upper())
      mac.focus()
      ignore(
        @js.any(
          mac.call_probe(
            "inspectElement",
            arg=@pw.JsValue::from_string("selectMac"),
          ),
        ),
      )
      network["dhcp"]["pool"] = @js.object_assign(
        @js.object_assign(@js.new_object(), pool),
        @js.from_entries([
          ("available", @js.any(0)),
          ("declined", @js.any(0)),
          ("bound", @js.any(49)),
        ]),
      )
      network["leases"] = items([
        @js.object_assign(
          @js.object_assign(@js.new_object(), peer),
          @js.from_entries([
            ("mac", @js.any("02:00:00:00:00:ac")),
            ("name", @js.any("old")),
            ("expires", @js.any("200")),
          ]),
        ),
      ])
      d.push()
      page
      .locator("#dhcp-status > span:nth-child(4)")
      .filter(has_text=if en { "No free" } else { "已无可用" })
      .wait_for()
      assert_true(page.locator("#dhcp-status > span:nth-child(3)").is_hidden())
      same(
        @js.any(
          mac.call_probe(
            "inspectElement",
            arg=@pw.JsValue::from_string("selection"),
          ),
        ),
        items([@js.any(true), @js.any(3), @js.any(8)]),
      )
      same(ip.input_value(), peer["address"].to_string())
      network["controller"] = @js.any("Stale")
      d.push()
      page.locator("#reservations > button:disabled").wait_for()
      assert_true(
        page
        .locator("#reservation-list > li:nth-child(1) > button")
        .is_disabled(),
      )
      assert_true(apply.is_disabled())
      assert_true(!mac.is_editable())
      same(
        storage.text_content().unwrap_or(""),
        if en {
          "Lease storage status unknown"
        } else {
          "无法确认租约存储状态"
        },
      )
      same(
        summary.text_content().unwrap_or(""),
        if en {
          "DHCP pool usage unknown"
        } else {
          "地址池用量未知"
        },
      )
      assert_true(page.locator("#dhcp-status > span:nth-child(4)").is_hidden())
      network["controller"] = @js.any("Current")
      d.push()
      until(() => d.refresh)
      assert_true(add.is_disabled())
      d.reconnect()
      page.locator("#reservations > button:enabled").wait_for()
      same(
        @js.any(
          mac.call_probe(
            "inspectElement",
            arg=@pw.JsValue::from_string("selection"),
          ),
        ),
        items([@js.any(true), @js.any(3), @js.any(8)]),
      )
      validation(
        "管理地址或预留地址已被其他设备占用", "Another device is using the management or reserved address.",
      )
      network["leases"]._get_by_index(0)["mac"] = @js.any(
        peer["mac"].to_string(),
      )
      network["dhcp"]["storage"] = @js.any("ReadOnly")
      d.push()
      page.locator("#reservations > button:disabled").wait_for()
      assert_true(!mac.is_editable())
      validation(
        "当前无法更改 DHCP 地址预留。", "DHCP reservations cannot be changed right now.",
      )
      network["dhcp"]["storage"] = @js.any("Ready")
      d.push()
      page.locator("#reservations > button:enabled").wait_for()
      ip.focus()
      ignore(
        @js.any(
          ip.call_probe(
            "inspectElement",
            arg=@pw.JsValue::from_string("selectIp"),
          ),
        ),
      )
      d.interrupt()
      page.locator("#reservations > button:disabled").wait_for()
      same(storage.get_attribute("data-state").unwrap_or(""), "unknown")
      same(
        @js.any(
          ip.call_probe(
            "inspectElement",
            arg=@pw.JsValue::from_string("selection"),
          ),
        ),
        items([@js.any(true), @js.any(2), @js.any(5)]),
      )
      d.reconnect()
      page.locator("#reservations > button:enabled").wait_for()
      same(storage.get_attribute("data-state").unwrap_or(""), "ready")
      same(
        @js.any(
          ip.call_probe(
            "inspectElement",
            arg=@pw.JsValue::from_string("selection"),
          ),
        ),
        items([@js.any(true), @js.any(2), @js.any(5)]),
      )
      same(ip.input_value(), peer["address"].to_string())
      let posts = wired_requests(d)
      async fn submit(button : @pw.Locator, path : String) -> Unit {
        let before = posts.length()
        button.click()
        until(() => posts.length() > before)
        same(posts[before]._get_by_index(0), "/api/v1/" + path)
      }
      submit(apply, "config")
      let plan = @js.object_assign(
        @js.object_assign(@js.new_object(), network["settings"]),
        @js.from_entries([("reservations", items([@js.any(peer)]))]),
      )
      same(
        items(posts),
        items([items([@js.any("/api/v1/config"), @js.any(plan)])]),
      )
      ignore(
        @js.object_assign(
          network,
          @js.from_entries([
            ("settings", @js.any(plan)),
            ("deadline", @js.any(130)),
            ("trial_id", @js.any("observed-trial")),
          ]),
        ),
      )
      d.push()
      let confirm = page.locator("#confirm:enabled")
      confirm.wait_for()
      assert_true(add.is_disabled())
      assert_true(!ip.is_editable())
      submit(confirm, "confirm")
      same(
        posts[1],
        items([
          @js.any("/api/v1/confirm"),
          @js.from_entries([
            ("deadline", @js.any(130)),
            ("trial_id", @js.any("observed-trial")),
          ]),
        ]),
      )
      network["deadline"] = @js.any(0)
      remove_key(network, "trial_id")
      d.push()
      result
      .filter(has_text=if en { "Settings saved." } else { "设置已保存" })
      .wait_for()
      ip.fill("10.42.0.122")
      submit(apply, "config")
      same(
        posts[2]._get_by_index(1)["reservations"],
        items([
          @js.object_assign(
            @js.object_assign(@js.new_object(), peer),
            @js.from_entries([("address", @js.any("10.42.0.122"))]),
          ),
        ]),
      )
      ignore(
        @js.object_assign(
          network,
          @js.from_entries([
            ("settings", @js.any(posts[2]._get_by_index(1))),
            ("deadline", @js.any(132)),
            ("trial_id", @js.any("second-trial")),
          ]),
        ),
      )
      d.push()
      confirm.wait_for()
      ignore(
        @js.object_assign(
          network,
          @js.from_entries([
            ("settings", @js.any(plan)),
            ("deadline", @js.any(0)),
          ]),
        ),
      )
      remove_key(network, "trial_id")
      d.push()
      result
      .filter(
        has_text=if en {
          "Previous settings restored."
        } else {
          "已恢复原设置"
        },
      )
      .wait_for()
      same(ip.input_value(), peer["address"].to_string())
      page.locator("#reservation-list > li:nth-child(1) > button").click()
      submit(apply, "config")
      let without = @js.object_assign(@js.new_object(), plan)
      remove_key(without, "reservations")
      same(posts[3], items([@js.any("/api/v1/config"), @js.any(without)]))
      ignore(
        @js.any(
          add.call_probe(
            "inspectElement",
            arg=@pw.JsValue::from_string("fillReservations"),
          ),
        ),
      )
      same(list.locator("li").count(), 32)
      assert_true(add.is_disabled())
      page.locator("#reservation-list > li:nth-child(1) > button").click()
      assert_true(add.is_enabled())
      ignore(inspect_page(page, "rtlReservations"))
      for width in [320, 1280] {
        page.set_viewport_size(width~, height=844)
        assert_true(inspect_page(page, "fits").cast())
        same(
          @js.any(
            mac.call_probe(
              "inspectElement",
              arg=@pw.JsValue::from_string("direction"),
            ),
          ),
          "ltr",
        )
      }
    })
  }
}

///|
async test "saved reservations survive reconnect while DHCP status is unavailable" {
  browser_slot.acquire()
  defer browser_slot.release()
  let browser = @pw.driver().chromium().launch(channel="chrome")
  defer @async.protect_from_cancel(() => browser.close())
  for lang in ["zh-CN", "en"] {
    run_case(() => {
      let d = dashboard(browser, lang)
      defer @async.protect_from_cancel(() => d.close())
      let page = d.page
      let network = d.network
      let posts = wired_requests(d)
      async fn submit(button : @pw.Locator, path : String) -> Unit {
        let before = posts.length()
        button.click()
        until(() => posts.length() > before)
        same(posts[before]._get_by_index(0), "/api/v1/" + path)
      }
      let second = @js.from_entries([
        ("mac", @js.any("02:00:00:00:00:ad")),
        ("address", @js.any("10.42.0.121")),
      ])
      let en = lang == "en"
      let panel = page.locator("#reservations")
      let rows = panel.locator("li")
      let remove = page.locator("#reservation-list > li:nth-child(1) > button")
      let gateway = page.locator("#set-gateway")
      page.locator("#wired-toggle").click()
      assert_true(panel.is_hidden())
      network["settings"]["reservations"] = items([
        @js.any(peer),
        @js.any(second),
      ])
      network["leases"] = items([
        @js.object_assign(
          @js.object_assign(@js.new_object(), peer),
          @js.from_entries([
            ("mac", @js.any("02:00:00:00:00:ac")),
            ("name", @js.any("other")),
            ("expires", @js.any("200")),
          ]),
        ),
      ])
      d.push()
      page
      .locator("#reservation-hint")
      .filter(
        has_text=if en {
          "only keep or remove"
        } else {
          "仅支持保留或删除"
        },
      )
      .wait_for()
      assert_true(page.locator("#dhcp-status").is_hidden())
      assert_true(page.locator("#reservations > button").is_hidden())
      same(rows.count(), 2)
      for input in panel.locator("input").all() {
        assert_true(!input.is_editable())
      }
      async fn save(expected : @js.Any, trial_id : String) -> Unit {
        let ticket = @js.from_entries([
          ("deadline", @js.any(130)),
          ("trial_id", @js.any(trial_id)),
        ])
        submit(page.locator("#apply:enabled"), "config")
        same(posts.remove(0), items([@js.any("/api/v1/config"), expected]))
        network["settings"] = expected
        ignore(@js.object_assign(network, ticket))
        d.push()
        let confirm = page.locator("#confirm:enabled")
        confirm.wait_for()
        if !@js.is_undefined(expected["reservations"]) {
          assert_true(remove.is_disabled())
        }
        submit(confirm, "confirm")
        same(posts.remove(0), items([@js.any("/api/v1/confirm"), ticket]))
        network["deadline"] = @js.any(0)
        remove_key(network, "trial_id")
        d.push()
        page
        .locator("#result")
        .filter(has_text=if en { "Settings saved." } else { "设置已保存" })
        .wait_for()
      }
      gateway.fill("192.0.2.9")
      save(
        @js.object_assign(
          @js.object_assign(@js.new_object(), network["settings"]),
          @js.from_entries([("gateway", @js.any("192.0.2.9"))]),
        ),
        "keep",
      )
      remove.click()
      gateway.fill("192.0.2.8")
      network["leases"] = items([])
      d.push()
      d.interrupt()
      page
      .locator("#reservation-list > li:nth-child(1) > button:disabled")
      .wait_for()
      d.reconnect()
      page
      .locator("#reservation-list > li:nth-child(1) > button:enabled")
      .wait_for()
      same(rows.count(), 1)
      same(
        page
        .locator("#reservation-list > li:nth-child(1) label:nth-child(2) input")
        .input_value(),
        second["address"],
      )
      assert_true(
        @js.any(
          gateway.call_probe(
            "inspectElement",
            arg=@pw.JsValue::from_string("focused"),
          ),
        ).cast(),
      )
      save(
        @js.object_assign(
          @js.object_assign(@js.new_object(), network["settings"]),
          @js.from_entries([
            ("gateway", @js.any("192.0.2.8")),
            ("reservations", items([@js.any(second)])),
          ]),
        ),
        "partial",
      )
      remove.click()
      let without = @js.object_assign(@js.new_object(), network["settings"])
      remove_key(without, "reservations")
      save(without, "last")
      assert_true(panel.is_hidden())
      same(posts.length(), 0)
    })
  }
}

///|
let peer : @js.Any = @js.json_parse(
  (
    #|{"mac":"02:00:00:00:00:ab","address":"10.42.0.120"}
  ),
)

///|
let pool : @js.Any = @js.json_parse(
  (
    #|{"offered":1,"bound":4,"declined":2,"held":1,"available":43,"total":51}
  ),
)

///|
async fn wired_requests(d : Dashboard) -> Array[@js.Any] {
  let posts = []
  ignore(
    d.page.route(
      "**/api/v1/{config,confirm}",
      route => {
        let req = route.request()
        let path = @js.new(@js.global_this()["URL"], [@js.any(req.url())])["pathname"]
        posts.push(items([path, @js.any(req.post_data_json().unwrap())]))
        route.fulfill_full(
          status=202,
          headers={ "X-OpenLepus-Code": "switching" },
          body=String("OK"),
        )
      },
      on_error=e => d.errors.push(e),
    ),
  )
  posts
}
