///|
async test "local setup uses the device address and the existing wired trial" {
  browser_slot.acquire()
  defer browser_slot.release()
  let browser = @pw.driver().chromium().launch(channel="chrome")
  defer @async.protect_from_cancel(() => browser.close())
  for lang in ["zh-CN", "en"] {
    for forwarded in [false, true] {
      run_case(() => {
        let original = "10.42.0.1"
        let next = "10.42.0.2"
        let origin = if forwarded {
          "https://127.0.0.1:9443"
        } else {
          "https://" + original
        }
        let d = dashboard(browser, lang, origin~)
        defer @async.protect_from_cancel(() => d.close())
        let page = d.page
        let network = d.network
        let en = lang == "en"
        let setup = page.locator("#setup")
        let edit = page.locator("#setup-edit")
        let address = page.locator("#set-lan")
        let result = page.locator("#result")
        assert_true(
          setup.is_hidden(),
          msg="older and configured devices skip setup",
        )
        network["setup_lan"] = @js.any(original)
        network["leases"] = items([
          @js.from_entries([
            ("name", @js.any("client")),
            ("mac", @js.any("02:00:00:00:02:01")),
            ("address", @js.any("10.42.0.120")),
            ("expires", @js.any("3600")),
          ]),
        ])
        d.push()
        page.locator("#setup[data-state=ready]").wait_for()
        same(
          setup.locator("h2").text_content().unwrap_or(""),
          if en {
            "Set up this router"
          } else {
            "首次设置"
          },
        )
        same(
          page.locator("#setup-address").text_content().unwrap_or(""),
          "https://" + original + "/",
        )
        for width in [320, 390, 800, 1280] {
          for color_scheme in ["dark", "light"] {
            page.set_viewport_size(width~, height=844)
            page.emulate_media(color_scheme=theme_of(color_scheme))
            assert_true(
              @js.any(
                edit.evaluate_full(
                  Function(element_probe),
                  arg=@pw.JsValue::from_string("buttonFits"),
                ),
              ).cast(),
            )
            if width <= 800 && !en {
              assert_true(
                @js.any(
                  page
                  .locator("#wifi-toggle")
                  .evaluate_full(
                    Function(element_probe),
                    arg=@pw.JsValue::from_string("bottomVisible"),
                  ),
                ).cast(),
                msg="keep network controls in view",
              )
            }
          }
        }
        page.set_viewport_size(width=320, height=844)
        edit.press("Enter")
        assert_true(
          @js.any(
            address.evaluate_full(
              Function(element_probe),
              arg=@pw.JsValue::from_string("focused"),
            ),
          ).cast(),
        )
        matches(
          page.locator("#setup-guide").inner_text(),
          if en {
            "No internet"
          } else {
            "无需接入外网"
          },
        )
        address.fill(network["settings"]["first"].to_string())
        page.locator("#apply").tap()
        matches(
          result.text_content().unwrap_or(""),
          if en {
            "DHCP pool"
          } else {
            "地址池"
          },
        )
        assert_true(page.locator("#setup-reconnect").is_hidden())
        address.fill(next)
        ignore(
          page.route(
            "**/api/v1/config",
            route => {
              same(
                @js.any(route.request().post_data_json().unwrap())["lan"],
                next,
              )
              return respond(
                route,
                @js.from_entries([
                  ("status", @js.any(202)),
                  (
                    "headers",
                    @js.from_entries([
                      ("X-OpenLepus-Code", @js.any("switching")),
                    ]),
                  ),
                  ("body", @js.any("accepted")),
                ]),
              )
            },
            times=1,
            on_error=e => d.errors.push(e),
          ),
        )
        page.locator("#apply").tap()
        result.filter(has_text="accepted").wait_for()
        network["wired_request"] = @js.any("Apply")
        d.push()
        page.locator("#setup-edit:disabled").wait_for()
        let route = page.locator("#setup-route").inner_text()
        matches(
          route,
          if forwarded {
            if en {
              "forwarding"
            } else {
              "本机转发"
            }
          } else if en {
            "fingerprint"
          } else {
            "证书指纹"
          },
        )
        if !forwarded {
          matches(
            route,
            if en {
              "original certificate fingerprint"
            } else {
              "原证书指纹"
            },
          )
        }
        d.interrupt()
        page.locator("#status[data-state=stale]").wait_for()
        for (id, ip) in [("next", next), ("fallback", original)] {
          let item = page.locator("#setup-" + id)
          same(item.inner_text(), "https://" + ip + "/")
          same(
            item.get_attribute("href").unwrap_or(""),
            if forwarded {
              ""
            } else {
              "https://" + ip + "/"
            },
          )
        }
        remove_key(network, "wired_request")
        network["settings"]["lan"] = @js.any(next)
        network["deadline"] = @js.any(130)
        network["trial_id"] = @js.any("trial")
        d.reconnect()
        page.locator("#setup[data-state=review]").wait_for()
        page.locator("#setup-next").wait_for()
        same(
          page.locator("#setup-address").text_content().unwrap_or(""),
          "https://" + next + "/",
        )
        edit.tap()
        assert_true(
          @js.any(
            page
            .locator("#confirm")
            .evaluate_full(
              Function(element_probe),
              arg=@pw.JsValue::from_string("focused"),
            ),
          ).cast(),
        )
        matches(
          page.locator("#setup-guide").inner_text(),
          if en {
            "Confirm and save"
          } else {
            "确认保存"
          },
        )
        d.tick(130)
        page.locator("#confirm:disabled").wait_for()
        assert_true(edit.is_disabled())
        network["deadline"] = @js.any(0)
        remove_key(network, "trial_id")
        network["settings"]["lan"] = @js.any(original)
        d.push()
        page.locator("#setup[data-state=ready]").wait_for()
        matches(
          result.text_content().unwrap_or(""),
          if en {
            "restored"
          } else {
            "已恢复"
          },
        )
        assert_true(page.locator("#setup-reconnect").is_hidden())
        network["deadline"] = @js.any(160)
        network["trial_id"] = @js.any("retry")
        d.push()
        page.locator("#confirm:enabled").wait_for()
        network["deadline"] = @js.any(0)
        remove_key(network, "trial_id")
        remove_key(network, "setup_lan")
        d.push()
        setup.wait_for(state=Hidden)
        matches(
          result.text_content().unwrap_or(""),
          if en {
            "saved"
          } else {
            "已保存"
          },
        )
        page.locator("#update-toggle").click()
        page.locator("#show-reset").click()
        let reset = page.locator("#reset-form").inner_text()
        assert_true(reset.contains(original))
        matches(
          reset,
          if en {
            "original certificate fingerprint"
          } else {
            "原证书指纹"
          },
        )
        matches(
          reset,
          if en {
            "setup card if available"
          } else {
            "如有设置卡"
          },
        )
        assert_true(inspect_page(page, "fits").cast())
      })
    }
  }
  for lang in ["zh-CN", "en"] {
    run_case(() => {
      let d = dashboard(browser, lang, origin="https://10.42.0.1")
      defer @async.protect_from_cancel(() => d.close())
      let page = d.page
      let network = d.network
      let result = page.locator("#result")
      let link = page.locator("#setup-next")
      network["setup_lan"] = @js.any(network["settings"]["lan"])
      d.push()
      page.locator("#setup-edit").click()
      page.locator("#set-lan").fill("10.42.0.2")
      ignore(
        page.route(
          "**/api/v1/config",
          route => {
            respond(
              route,
              @js.from_entries([
                ("status", @js.any(202)),
                (
                  "headers",
                  @js.from_entries([("X-OpenLepus-Code", @js.any("switching"))]),
                ),
                ("body", @js.any("accepted")),
              ]),
            )
          },
          times=1,
          on_error=e => d.errors.push(e),
        ),
      )
      page.locator("#apply").click()
      result.filter(has_text="accepted").wait_for()
      d.tick(101)
      page.locator("#uptime[data-seconds=\"101\"]").wait_for()
      assert_true(link.is_visible())
      d.interrupt()
      page.locator("#status[data-state=stale]").wait_for()
      assert_true(link.is_visible())
      d.reconnect()
      page.locator("#status[data-state=fresh]").wait_for()
      assert_true(link.is_hidden())
      same(result.text_content().unwrap_or(""), "")
      assert_true(page.locator("#setup[data-state=ready]").is_visible())
      network["deadline"] = @js.any(140)
      network["trial_id"] = @js.any("observed")
      network["settings"]["lan"] = @js.any("10.42.0.2")
      d.push()
      page.locator("#confirm:enabled").wait_for()
      d.interrupt()
      page.locator("#status[data-state=stale]").wait_for()
      network["settings"]["first"] = @js.any("10.42.0.110")
      network["deadline"] = @js.any(0)
      remove_key(network, "trial_id")
      remove_key(network, "setup_lan")
      d.reconnect()
      page.locator("#status[data-state=fresh]").wait_for()
      assert_true(page.locator("#setup").is_hidden())
      same(
        result.text_content().unwrap_or(""),
        if lang == "en" {
          "Trial ended."
        } else {
          "试用已结束。"
        },
      )
    })
  }
  run_case(() => {
    let d = dashboard(browser, "en")
    defer @async.protect_from_cancel(() => d.close())
    let page = d.page
    let network = d.network
    network["setup_lan"] = @js.any(network["settings"]["lan"])
    network["wireless"]["ssid"] = @js.any("منزل-Lab 5G")
    d.push()
    page.locator("#setup[data-state=ready]").wait_for()
    ignore(inspect_page(page, "rtlSetup"))
    page.locator("#setup-edit").tap()
    for width in [320, 1280] {
      page.set_viewport_size(width~, height=844)
      assert_true(inspect_page(page, "fits").cast())
      same(
        page.locator("#wifi-name").text_content().unwrap_or(""),
        network["wireless"]["ssid"],
      )
      same(page.locator("#set-lan").input_value(), network["setup_lan"])
      same(
        @js.any(
          page
          .locator("#setup-address")
          .evaluate_full(
            Function(element_probe),
            arg=@pw.JsValue::from_string("direction"),
          ),
        ),
        "ltr",
      )
    }
  })
}

///|
async test "wired IPv4 drafts validate locally and survive live lease changes" {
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
      fn field(id : String) -> @pw.Locator {
        page.locator("#set-" + id)
      }
      async fn fill(id : String, text : String) -> Unit {
        field(id).fill(text)
      }
      async fn invalid(zh : String, english : String) -> Unit {
        page.locator("#apply").click()
        same(
          page.locator("#result").text_content().unwrap_or(""),
          if en {
            english
          } else {
            zh
          },
        )
        assert_true(inspect_page(page, "fits").cast())
      }
      page.locator("#wired-toggle").click()
      same(field("wan-prefix").input_value(), "24")
      same(field("lan-prefix").input_value(), "24")
      same(field("resolver").input_value(), network["settings"]["resolver"])
      for (width, color_scheme) in [(320, "dark"), (1024, "light")] {
        page.set_viewport_size(width~, height=844)
        page.emulate_media(color_scheme=theme_of(color_scheme))
        for id in ["lan-prefix", "wan-prefix", "resolver"] {
          let input = field(id)
          assert_true(input.is_visible())
          assert_true(
            @js.any(
              input.evaluate_full(
                Function(element_probe),
                arg=@pw.JsValue::from_string("hasLabel"),
              ),
            ).cast(),
          )
        }
        fill("wan-prefix", "31")
        invalid(
          "外网前缀长度须为 1 至 30 的整数", "Enter a WAN prefix length from 1 to 30.",
        )
        fill("wan-prefix", "26")
        fill("gateway", "192.0.2.65")
        invalid(
          "网关须为外网子网内的另一个可用地址", "Use a different host address in the WAN subnet for the gateway.",
        )
        fill("gateway", "192.0.2.1")
        fill("lan-prefix", "0")
        invalid(
          "局域网前缀长度须为 1 至 30 的整数", "Enter a LAN prefix length from 1 to 30.",
        )
        fill("lan-prefix", "23")
        fill("resolver", "10.42.1.2")
        invalid(
          "请使用可通过外网访问的上游 DNS 地址", "Use an upstream DNS address reachable through the WAN.",
        )
        fill("resolver", "192.0.2.9")
      }
      fill("wan", "10.42.1.3")
      fill("gateway", "10.42.1.1")
      invalid(
        "外网、局域网和无线子网不能重叠", "WAN, LAN and wireless subnets must not overlap.",
      )
      fill("wan", "192.0.2.3")
      fill("gateway", "192.0.2.1")
      fill("lan", "10.42.0.90")
      network["leases"] = items([
        @js.from_entries([
          ("name", @js.any("new")),
          ("address", @js.any("10.42.0.90")),
          ("mac", @js.any("02:00:00:00:00:90")),
          ("expires", @js.any("130")),
        ]),
      ])
      d.push()
      page.locator("#leases").filter(has_text="10.42.0.90").wait_for()
      assert_true(
        @js.any(
          field("lan").evaluate_full(
            Function(element_probe),
            arg=@pw.JsValue::from_string("focused"),
          ),
        ).cast(),
      )
      same(field("lan-prefix").input_value(), "23")
      same(field("resolver").input_value(), "192.0.2.9")
      invalid(
        "管理地址与已分配的租约冲突", "The management address conflicts with an active lease.",
      )
    })
  }
}

///|
async test "WAN leases expire on device time without replacing a wired draft" {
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
      page.set_viewport_size(width=320, height=844)
      page.emulate_media(
        color_scheme=theme_of(if en { "dark" } else { "light" }),
      )
      page.locator("#wired-toggle").click()
      let mode = page.get_by_role(
        Checkbox,
        name=if en {
          "Obtain WAN settings via DHCP"
        } else {
          "通过 DHCP 获取外网设置"
        },
      )
      let source = page.locator("#wan-source")
      same(
        source.text_content().unwrap_or(""),
        if en {
          "Static"
        } else {
          "静态"
        },
      )
      let resolver = page.locator("#set-resolver")
      resolver.fill("192.0.2.9")
      mode.check()
      for id in ["wan", "wan-prefix", "resolver", "gateway"] {
        assert_true(page.locator("#set-" + id).is_hidden())
      }
      mode.uncheck()
      same(resolver.input_value(), "192.0.2.9")
      network["settings"]["wan_mode"] = @js.any("Dhcp")
      network["uplink"] = @js.from_entries([("state", @js.any("Waiting"))])
      network["wan"]["address"] = @js.any("")
      d.tick(101)
      source
      .filter(has_text=if en { "DHCP · Waiting" } else { "DHCP · 等待中" })
      .wait_for()
      assert_true(mode.is_checked())
      let draft = page.locator("#set-first")
      draft.fill("10.42.0.123")
      network["uplink"] = @js.from_entries([
        ("state", @js.any("Bound")),
        (
          "address",
          @js.from_entries([
            ("address", @js.any("198.51.100.60")),
            ("prefix", @js.any(25)),
          ]),
        ),
        ("gateway", @js.any("198.51.100.1")),
        ("resolver", @js.any("203.0.113.54")),
        ("expires_at", @js.any("160")),
      ])
      network["wan"]["address"] = @js.any("198.51.100.60/25")
      d.tick(102)
      source
      .filter(has_text=if en { "DHCP · Bound" } else { "DHCP · 已获取" })
      .wait_for()
      same(
        page.locator("#wan-ip").text_content().unwrap_or(""),
        "198.51.100.60/25",
      )
      same(
        page.locator("#wan-resolver").text_content().unwrap_or(""),
        "203.0.113.54",
      )
      same(
        page.locator("#gateway-target").text_content().unwrap_or(""),
        "198.51.100.1",
      )
      assert_true(inspect_page(page, "fits").cast())
      d.tick(160)
      source
      .filter(has_text=if en { "DHCP · Expired" } else { "DHCP · 已失效" })
      .wait_for()
      for id in ["wan-ip", "gateway-target", "wan-resolver"] {
        same(page.locator("#" + id).text_content().unwrap_or(""), "—")
      }
      same(draft.input_value(), "10.42.0.123")
      assert_true(
        @js.any(
          draft.evaluate_full(
            Function(element_probe),
            arg=@pw.JsValue::from_string("focused"),
          ),
        ).cast(),
      )
      mode.uncheck()
      same(resolver.input_value(), network["settings"]["resolver"])
    })
  }
}

///|
async test "network observations use the device clocks and preserve unknown results" {
  browser_slot.acquire()
  defer browser_slot.release()
  let browser = @pw.driver().chromium().launch(channel="chrome")
  defer @async.protect_from_cancel(() => browser.close())
  for lang in ["zh-CN", "en"] {
    run_case(() => {
      let d = dashboard(browser, lang, radio_only=true)
      defer @async.protect_from_cancel(() => d.close())
      let page = d.page
      let network = d.network
      same(page.locator("input").count(), 0)
      same(
        page.locator("#wifi-name").text_content().unwrap_or(""),
        network["wireless"]["ssid"],
      )
      page.locator("#wifi-state[data-state=up]").wait_for()
      d.interrupt()
      page.locator("#wifi-state[data-state=unknown]").wait_for()
      d.reconnect()
      page.locator("#wifi-state[data-state=up]").wait_for()
      remove_key(network, "wireless")
      network["evidence"]["radio"] = @js.from_entries([
        ("source", @js.any("Inventory")),
        ("at", @js.any("100")),
        ("state", @js.any("Absent")),
        ("stations_known", @js.any(false)),
      ])
      d.push()
      page.locator("#wifi-state[data-state=absent]").wait_for()
      same(page.locator("#wifi-name").text_content().unwrap_or(""), "")
    })
    run_case(() => {
      let d = dashboard(browser, lang)
      defer @async.protect_from_cancel(() => d.close())
      let page = d.page
      let network = d.network
      let en = lang == "en"
      async fn state(id : String, value : String) -> Unit {
        page.locator("#" + id + "[data-state=" + value + "]").wait_for()
      }
      async fn content(id : String) -> String {
        page.locator("#" + id).text_content().unwrap_or("")
      }
      let evidence = network["evidence"]
      let wireless = network["wireless"]
      let mac = "02:00:00:00:01:02"
      let expired = if en { "Expired" } else { "已过期" }
      let unknown = if en { "Expiry unknown" } else { "有效期未知" }
      async fn lifetime() -> FixedArray[String] {
        page.locator("#leases li :last-child").all_text_contents()
      }
      same(
        content("internet"),
        if en {
          "Internet access unverified"
        } else {
          "公网连通性未验证"
        },
      )
      same(content("lease-count"), "0")
      network["online"] = @js.any(false)
      evidence["wired_dhcp_epoch"] = @js.any("2000000000")
      network["leases"] = items(
        ["1999999999", "0", "2000000003"].mapi((i, expires) => {
          @js.from_entries([
            ("name", @js.any("device-" + i.to_string())),
            ("address", @js.any("10.42.0.10" + i.to_string())),
            (
              "mac",
              @js.any(
                if i != 0 {
                  "02:00:00:00:02:0" + i.to_string()
                } else {
                  mac
                },
              ),
            ),
            ("expires", @js.any(expires)),
          ])
        }),
      )
      wireless["stations"] = items([@js.any(mac)])
      d.tick(101)
      page.locator("#wifi-clients").filter(has_text=mac).wait_for()
      same(content("lease-count"), "3")
      same(content("gateway-target"), evidence["gateway_ping"]["target"])
      same(
        content("wan-link"),
        if en {
          "Gateway reachable"
        } else {
          "网关可达"
        },
      )
      matches(
        content("wifi-when"),
        if en {
          "Access point.*1 s ago"
        } else {
          "接入点.*1 秒前"
        },
      )
      same(
        vector(lifetime()[0:2].to_owned()),
        items([
          @js.any(expired),
          @js.any(if en { "No expiry" } else { "永久租约" }),
        ]),
      )
      matches(lifetime()[2], if en { "2.*left" } else { "剩余.*2" })
      wireless["stations"] = items([])
      d.tick(105)
      page
      .locator("#wifi-clients")
      .filter(
        has_text=if en {
          "No associated stations"
        } else {
          "暂无关联设备"
        },
      )
      .wait_for()
      same(content("lease-count"), "3")
      same(lifetime()[2], expired)
      state("wan-link", "up")
      d.tick(106)
      for id in ["gateway-when", "wifi-when", "lease-when"] {
        state(id, "expired")
        matches(
          content(id),
          if en {
            "Stale · 6 s ago"
          } else {
            "已过期 · 6 秒前"
          },
        )
      }
      same(
        page.locator("#controller").get_attribute("data-state").unwrap_or(""),
        "current",
      )
      assert_true(page.locator("#apply").is_enabled())
      same(
        lifetime(),
        items([@js.any(unknown), @js.any(unknown), @js.any(unknown)]),
      )
      state("wan-link", "unknown")
      state("wifi-state", "unknown")
      evidence["sampled_at"] = @js.any("106")
      evidence["radio"]["at"] = @js.any("106")
      evidence["gateway_ping"]["at"] = @js.any("106")
      evidence["radio"]["stations_known"] = @js.any(false)
      evidence["gateway_ping"]["result"] = @js.any("Unverified")
      d.push()
      state("wifi-state", "up")
      same(
        content("wifi-clients"),
        if en {
          "Station list unavailable"
        } else {
          "关联列表不可用"
        },
      )
      same(
        content("wan-link"),
        if en {
          "Gateway unknown"
        } else {
          "网关状态未知"
        },
      )
      evidence["gateway_ping"]["result"] = @js.any("Reply")
      network["settings"]["gateway"] = @js.any("192.0.2.3")
      d.push()
      state("gateway-when", "unknown")
      same(content("gateway-target"), network["settings"]["gateway"])
      state("wan-link", "unknown")
      for
        (value, expected) in [
          ("Unready", "unready"),
          ("Unknown", "unknown"),
          ("Disabled", "disabled"),
        ] {
        evidence["radio"]["state"] = @js.any(value)
        wireless["enabled"] = @js.any(value != "Disabled")
        d.push()
        state("wifi-state", expected)
      }
      remove_key(network, "wireless")
      evidence["radio"] = @js.from_entries([
        ("source", @js.any("Inventory")),
        ("state", @js.any("Absent")),
        ("stations_known", @js.any(false)),
        ("at", @js.any("106")),
      ])
      d.push()
      state("wifi-state", "absent")
      same(
        content("wifi-state"),
        if en {
          "No radio detected"
        } else {
          "未检测到无线设备"
        },
      )
      matches(
        content("wifi-when"),
        if en {
          "Radio inventory"
        } else {
          "硬件清单"
        },
      )
      assert_true(page.locator("#wifi-toggle").is_hidden())
      assert_true(page.locator("#apply").is_enabled())
      evidence["radio"]["state"] = @js.any("Unknown")
      network["leases"] = items([])
      remove_key(evidence, "wired_dhcp_epoch")
      d.push()
      state("wifi-state", "unknown")
      same(
        content("wifi-state"),
        if en {
          "Status unavailable"
        } else {
          "状态不可用"
        },
      )
      same(content("lease-count"), "—")
      same(
        content("lease-empty"),
        if en {
          "Lease table unavailable"
        } else {
          "无法读取租约"
        },
      )
      assert_true(page.locator("#wifi-apply").is_disabled())
      remove_key(network, "evidence")
      network["online"] = @js.any(true)
      wireless["enabled"] = @js.any(true)
      wireless["stations"] = items([@js.any(mac)])
      network["wireless"] = @js.any(wireless)
      d.push()
      state("wifi-when", "unknown")
      state("wifi-state", "unknown")
      state("wan-link", "unknown")
      assert_true(!content("wifi-clients").contains(mac))
      network["evidence"] = @js.any(evidence)
      network["settings"]["gateway"] = @js.any(
        evidence["gateway_ping"]["target"],
      )
      evidence["radio"] = @js.from_entries([
        ("source", @js.any("AccessPoint")),
        ("state", @js.any("Ready")),
        ("stations_known", @js.any(true)),
        ("at", @js.any("106")),
      ])
      evidence["wired_dhcp_epoch"] = @js.any("2000000006")
      d.push()
      state("wan-link", "up")
      d.interrupt()
      state("status", "stale")
      for id in ["gateway-when", "wifi-when", "lease-when"] {
        state(id, "unknown")
      }
      d.reconnect()
      state("wan-link", "up")
      state("wifi-state", "up")
      same(content("lease-count"), "0")
      same(
        content("internet"),
        if en {
          "Internet access unverified"
        } else {
          "公网连通性未验证"
        },
      )
    })
  }
}

///|
async test "network controls fit above lease and DNS details" {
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
      let mac = "02:00:00:00:01:02"
      network["leases"] = items([
        @js.from_entries([
          ("name", @js.any("client")),
          ("mac", @js.any("02:00:00:00:02:01")),
          ("address", @js.any("10.42.0.120")),
          ("expires", @js.any("3600")),
        ]),
      ])
      network["wireless"]["stations"] = items([@js.any(mac)])
      let wired = @js.from_entries([
        ("at", @js.any("100")),
        ("readiness", @js.any("Ready")),
        ("local_only", @js.any(false)),
        ("has_resolver", @js.any(true)),
        ("queries", @js.any("12")),
        ("cache_hits", @js.any("3")),
        ("local_hits", @js.any("4")),
        ("forwarded", @js.any("5")),
        ("timeouts", @js.any("0")),
        ("servfail", @js.any("0")),
        ("refused", @js.any("0")),
        ("other_failures", @js.any("0")),
        ("alternate_attempts", @js.any("0")),
        ("alternate_successes", @js.any("0")),
      ])
      network["dns"] = @js.from_entries([
        ("wired", @js.any(wired)),
        (
          "wireless",
          @js.object_assign(
            @js.object_assign(@js.new_object(), wired),
            @js.from_entries([
              ("local_only", @js.any(true)),
              ("has_resolver", @js.any(false)),
            ]),
          ),
        ),
      ])
      d.push()
      page.locator("#wifi-clients").filter(has_text=mac).wait_for()
      page.locator("#dns-wireless-local").wait_for()
      page.locator("#dns-wired-local").wait_for()
      same(page.locator("#leases li:visible").count(), 1)
      for sampled in [false, true] {
        if sampled {
          d.tick(101)
          page.locator("#traffic-plot[data-points='1']").wait_for()
        }
        for width in [320, 390, 800, 1280] {
          for color_scheme in ["dark", "light"] {
            page.set_viewport_size(width~, height=844)
            page.emulate_media(color_scheme=theme_of(color_scheme))
            let bounds = inspect_page(page, "networkControls")
            assert_true(inspect_page(page, "fits").cast())
            for b in @js.array_from(bounds) {
              assert_true(
                (
                  (
                    (
                      (number(b["top"]) >= 0.0 && number(b["bottom"]) <= 844.0) &&
                      number(b["left"]) >= 0.0
                    ) &&
                    number(b["right"]) <= width.to_double()
                  ) &&
                  number(b["width"]) >= 44.0
                ) &&
                number(b["height"]) >= 44.0,
                msg=@js.json_stringify(b),
              )
            }
          }
        }
      }
    })
  }
}

///|
async test "DNS distinguishes local checks, upstream results and missing counters" {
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
      let wired = page.locator("#dns-wired")
      let radio = page.locator("#dns-wireless")
      async fn state(selector : String, value : String) -> Unit {
        page
        .locator(selector + "[data-state=\"" + value + "\"]")
        .wait_for(state=Attached)
      }
      async fn check(id : String, expected : String) -> Unit {
        page.locator("#dns-" + id).filter(has_text=expected).wait_for()
        same(page.locator("#dns-" + id).text_content().unwrap_or(""), expected)
      }
      let missing = if en {
        "Readings unavailable"
      } else {
        "观测数据不可用"
      }
      let ready = if en { "Local service ready" } else { "本地服务就绪" }
      let unknown = if en {
        "No recent upstream result"
      } else {
        "暂无近期上游结果"
      }
      assert_true(page.locator("#dns").is_hidden(), msg="no DNS measurements")
      network["dns"] = @js.new_object()
      d.push()
      check("wired-local", missing)
      check("wireless-local", missing)
      let empty = @js.from_entries([
        ("at", @js.any("100")),
        ("readiness", @js.any("Ready")),
        ("local_only", @js.any(false)),
        ("has_resolver", @js.any(true)),
        ("queries", @js.any("0")),
        ("cache_hits", @js.any("0")),
        ("local_hits", @js.any("0")),
        ("forwarded", @js.any("0")),
        ("timeouts", @js.any("0")),
        ("servfail", @js.any("0")),
        ("refused", @js.any("0")),
        ("other_failures", @js.any("0")),
        ("alternate_attempts", @js.any("0")),
        ("alternate_successes", @js.any("0")),
      ])
      let sample = @js.object_assign(@js.new_object(), empty)
      network["dns"]["wired"] = sample
      network["dns"]["wireless"] = @js.object_assign(
        @js.object_assign(@js.new_object(), empty),
        @js.from_entries([
          ("local_only", @js.any(true)),
          ("has_resolver", @js.any(false)),
        ]),
      )
      d.push()
      check("wired-local", ready)
      check("wired-upstream", unknown)
      check(
        "wireless-upstream",
        if en {
          "Local only"
        } else {
          "仅限本地解析"
        },
      )
      wired.locator("summary").press("Enter")
      radio.locator("summary").tap()
      check("wired-queries", "0")
      check("wireless-local-hits", "0")
      same(radio.locator("dt:visible").count(), 3)
      same(wired.locator("dt:visible").count(), 11)
      same(
        wired.locator("dt").nth(3).text_content().unwrap_or(""),
        if en {
          "Local overload rejections"
        } else {
          "本地过载拒绝"
        },
      )
      check(
        "wired-capacity-rejections",
        if en {
          "Not reported"
        } else {
          "未上报"
        },
      )
      sample["capacity_rejections"] = @js.any("0")
      d.push()
      check("wired-capacity-rejections", "0")
      ignore(
        @js.object_assign(
          sample,
          @js.from_entries([
            ("queries", @js.any("18446744073709551615")),
            ("cache_hits", @js.any("1024")),
            ("local_hits", @js.any("4")),
            ("capacity_rejections", @js.any("12")),
            ("forwarded", @js.any("5")),
            ("timeouts", @js.any("6")),
            ("servfail", @js.any("7")),
            ("refused", @js.any("8")),
            ("other_failures", @js.any("9")),
            ("alternate_attempts", @js.any("3")),
            ("alternate_successes", @js.any("2")),
            ("upstream", @js.any("Timeout")),
            ("upstream_at", @js.any("95")),
          ]),
        ),
      )
      d.push()
      check(
        "wired-upstream",
        if en {
          "Upstream timed out"
        } else {
          "上游超时"
        },
      )
      check("wired-local", ready)
      same(
        wired.locator("dd").all_text_contents(),
        items([
          @js.any("18,446,744,073,709,551,615"),
          @js.any("4"),
          @js.any("1,024"),
          @js.any("12"),
          @js.any("5"),
          @js.any("6"),
          @js.any("7"),
          @js.any("8"),
          @js.any("9"),
          @js.any("3"),
          @js.any("2"),
        ]),
      )
      remove_key(sample, "capacity_rejections")
      d.push()
      check(
        "wired-capacity-rejections",
        if en {
          "Not reported"
        } else {
          "未上报"
        },
      )
      check("wired-servfail", "7")
      same(page.locator("#service-health").text_content().unwrap_or(""), "")
      ignore(
        @js.any(
          wired
          .locator("dt,strong")
          .evaluate_all_full(
            Function(element_probe),
            arg=@pw.JsValue::from_string("expandLabels"),
          ),
        ),
      )
      for color_scheme in ["light", "dark"] {
        page.emulate_media(color_scheme=theme_of(color_scheme))
        for width in [320, 390, 800, 1280] {
          page.set_viewport_size(width~, height=844)
          for dir in ["rtl", "ltr"] {
            assert_true(
              inspect_page(page, "dnsLayout", arg=@js.any(dir)).cast(),
              msg=width.to_string() + " " + color_scheme + " " + dir,
            )
          }
        }
      }
      page.locator("#wired-toggle").click()
      let draft = page.locator("#set-lan")
      draft.fill("10.42.0.9")
      d.tick(101)
      check("wired-upstream", unknown)
      check("wired-cache-hits", "1,024")
      assert_true(
        @js.any(
          draft.evaluate_full(
            Function(element_probe),
            arg=@pw.JsValue::from_string("focused"),
          ),
        ).cast(),
      )
      same(draft.input_value(), "10.42.0.9")
      sample["has_resolver"] = @js.any(false)
      d.push()
      check(
        "wired-upstream",
        if en {
          "No upstream server"
        } else {
          "无上游服务器"
        },
      )
      ignore(
        @js.object_assign(
          sample,
          @js.from_entries([
            ("has_resolver", @js.any(true)),
            ("upstream", @js.any("Answer")),
            ("upstream_at", @js.any("100")),
            ("readiness", @js.any("TimedOut")),
          ]),
        ),
      )
      d.push()
      check(
        "wired-local",
        if en {
          "Local check timed out"
        } else {
          "本地检查超时"
        },
      )
      check(
        "wired-upstream",
        if en {
          "Upstream answered"
        } else {
          "上游已应答"
        },
      )
      network["evidence"]["radio"]["state"] = @js.any("Disabled")
      network["evidence"]["radio"]["stations_known"] = @js.any(false)
      d.push()
      check("wireless-local", if en { "Disabled" } else { "已停用" })
      assert_true(radio.locator("dl").is_hidden())
      d.tick(106)
      check(
        "wired-local",
        if en {
          "Stale · 6 s ago"
        } else {
          "已过期 · 6 秒前"
        },
      )
      assert_true(wired.locator("dl").is_hidden())
      network["evidence"]["sampled_at"] = @js.any("106")
      sample["at"] = @js.any("106")
      sample["readiness"] = @js.any("Ready")
      d.push()
      check("wired-local", ready)
      check("wired-upstream", unknown)
      network["controller"] = @js.any("Stale")
      d.push()
      check("wired-local", missing)
      assert_true(wired.locator("dl").is_hidden())
      network["controller"] = @js.any("Current")
      d.reconnect()
      check("wired-local", ready)
      d.interrupt()
      state("#status", "stale")
      check("wired-local", missing)
      same(wired.locator("dd").first().text_content().unwrap_or(""), "")
      remove_key(network["dns"], "wired")
      d.reconnect()
      state("#status", "fresh")
      check("wired-local", missing)
      network["dns"]["wired"] = @js.object_assign(
        @js.object_assign(@js.new_object(), empty),
        @js.from_entries([("at", @js.any("106"))]),
      )
      d.push()
      check("wired-queries", "0")
      check("wired-upstream", unknown)
      network["settings"]["wan_mode"] = @js.any("Dhcp")
      network["uplink"] = @js.from_entries([
        ("state", @js.any("Bound")),
        (
          "address",
          @js.from_entries([
            ("address", @js.any("192.0.2.2")),
            ("prefix", @js.any(24)),
          ]),
        ),
        ("gateway", @js.any("192.0.2.1")),
        ("resolver", @js.any("203.0.113.54")),
        ("expires_at", @js.any("107")),
      ])
      ignore(
        @js.object_assign(
          network["dns"]["wired"],
          @js.from_entries([
            ("queries", @js.any("1")),
            ("forwarded", @js.any("1")),
            ("upstream", @js.any("Answer")),
            ("upstream_at", @js.any("106")),
          ]),
        ),
      )
      d.push()
      check(
        "wired-upstream",
        if en {
          "Upstream answered"
        } else {
          "上游已应答"
        },
      )
      d.tick(107)
      check(
        "wired-upstream",
        if en {
          "No upstream server"
        } else {
          "无上游服务器"
        },
      )
      check("wired-local", ready)
      check("wired-forwarded", "1")
      same(page.locator("#wan-resolver").text_content().unwrap_or(""), "—")
      remove_key(network, "dns")
      d.push()
      page.locator("#dns").wait_for(state=Hidden)
    })
  }
}

///|
async test "scoped service reviews expire on a gap and never replay a lost result" {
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
      page.set_viewport_size(width=320, height=844)
      let submitted = []
      ignore(
        page.route(
          "**/api/v1/service/manager",
          route => respond(route, @js.from_entries([("status", @js.any(503))])),
          on_error=e => d.errors.push(e),
        ),
      )
      ignore(
        page.route(
          "**/api/v1/service/network",
          route => respond(route, @js.from_entries([("status", @js.any(503))])),
          on_error=e => d.errors.push(e),
        ),
      )
      ignore(
        page.route(
          "**/api/v1/service/restart",
          route => {
            if route.request().http_method() == "GET" {
              return respond(
                route,
                @js.from_entries([
                  (
                    "json",
                    @js.from_entries([
                      ("owner", @js.any("controller-1")),
                      ("lan-dnsd", @js.any("7")),
                      ("lan-dhcpd", @js.null()),
                      ("httpd", @js.null()),
                      ("ntpd", @js.null()),
                    ]),
                  ),
                ]),
              )
            }
            submitted.push(@js.any(route.request().post_data_json().unwrap()))
            return route.abort()
          },
          on_error=e => d.errors.push(e),
        ),
      )
      page.locator("#diagnostics summary").click()
      let refresh = page.locator("#service-restart-refresh")
      let confirm = page.locator("#service-restart-confirm")
      async fn review() -> Unit {
        refresh.click()
        page.locator("#service-restart-dns:enabled").click()
        assert_true(
          @js.any(
            page
            .locator("#service-restart-cancel")
            .evaluate_full(
              Function(element_probe),
              arg=@pw.JsValue::from_string("focused"),
            ),
          ).cast(),
        )
        assert_true(page.locator("#service-restart-dhcp").is_disabled())
        assert_true(inspect_page(page, "fits").cast())
      }
      review()
      d.interrupt()
      page.locator("#status[data-state=stale]").wait_for()
      assert_true(confirm.is_disabled())
      assert_true(refresh.is_disabled())
      d.reconnect()
      review()
      confirm.click()
      page
      .locator("#service-restart-feedback")
      .filter(has_text=if lang == "en" { "unknown" } else { "无法确认" })
      .wait_for()
      network["controller"] = @js.any("Stale")
      d.push()
      page.locator("#service-restart-refresh:disabled").wait_for()
      network["controller"] = @js.any("Current")
      d.reconnect()
      page.locator("#service-restart-refresh:enabled").wait_for()
      assert_true(confirm.is_disabled())
      same(
        vector(submitted),
        items([
          @js.from_entries([
            ("owner", @js.any("controller-1")),
            ("target", @js.any("lan-dnsd")),
            ("epoch", @js.any("7")),
          ]),
        ]),
      )
    })
  }
}

///|
async test "HTTPS recovery queries one operation while NTP uses the reviewed epoch" {
  browser_slot.acquire()
  defer browser_slot.release()
  let browser = @pw.driver().chromium().launch(channel="chrome")
  defer @async.protect_from_cancel(() => browser.close())
  for lang in ["zh-CN", "en"] {
    run_case(() => {
      let d = dashboard(browser, lang)
      defer @async.protect_from_cancel(() => d.close())
      let page = d.page
      page.set_viewport_size(width=320, height=844)
      let snapshot = @js.from_entries([
        ("owner", @js.any("controller-1")),
        ("httpd", @js.any("4")),
        ("ntpd", @js.any("6")),
        ("lan-dnsd", @js.null()),
        ("lan-dhcpd", @js.null()),
      ])
      let writes = []
      let queries = []
      let done = @js.from_entries([
        ("status", @js.any(202)),
        (
          "headers",
          @js.from_entries([
            ("X-OpenLepus-Code", @js.any("service_restart_done")),
          ]),
        ),
        (
          "body",
          @js.any(
            if lang == "en" {
              "Service restarted."
            } else {
              "服务已重启"
            },
          ),
        ),
      ])
      ignore(
        page.route(
          "**/api/v1/service/manager",
          route => respond(route, @js.from_entries([("status", @js.any(503))])),
          on_error=e => d.errors.push(e),
        ),
      )
      ignore(
        page.route(
          "**/api/v1/service/network",
          route => respond(route, @js.from_entries([("status", @js.any(503))])),
          on_error=e => d.errors.push(e),
        ),
      )
      ignore(
        page.route(
          "**/api/v1/service/restart",
          route => {
            if route.request().http_method() == "GET" {
              return respond(
                route,
                @js.from_entries([("json", @js.any(snapshot))]),
              )
            }
            writes.push(@js.any(route.request().post_data_json().unwrap()))
            if writes.last().unwrap()["target"].to_string() == "ntpd" {
              return respond(route, done)
            }
            d.interrupt()
            return route.abort()
          },
          on_error=e => d.errors.push(e),
        ),
      )
      ignore(
        page.route(
          "**/api/v1/service/restart/result",
          route => {
            queries.push(@js.any(route.request().post_data_json().unwrap()))
            d.reconnect()
            return respond(route, done)
          },
          on_error=e => d.errors.push(e),
        ),
      )
      page.locator("#diagnostics summary").click()
      for role in ["ntp", "https"] {
        page.locator("#service-restart-refresh").click()
        page.locator("#service-restart-" + role + ":enabled").click()
        assert_true(inspect_page(page, "fits").cast())
        page.locator("#service-restart-confirm").click()
        page
        .locator("#service-restart-feedback")
        .filter(has_text=done["body"].to_string())
        .wait_for()
      }
      matches(writes[1]["operation"].to_string(), "^[0-9a-f-]{36}$")
      same(
        vector(writes),
        items([
          @js.from_entries([
            ("owner", @js.any(snapshot["owner"])),
            ("target", @js.any("ntpd")),
            ("epoch", @js.any("6")),
          ]),
          @js.from_entries([
            ("owner", @js.any(snapshot["owner"])),
            ("target", @js.any("httpd")),
            ("epoch", @js.any("4")),
            ("operation", @js.any(writes[1]["operation"])),
          ]),
        ]),
      )
      same(vector(queries), items([@js.any(writes[1])]))
    })
  }
}

///|
async test "manager recovery checks the original result and never resends the command" {
  let role = "manager"
  browser_slot.acquire()
  defer browser_slot.release()
  let browser = @pw.driver().chromium().launch(channel="chrome")
  defer @async.protect_from_cancel(() => browser.close())
  for lang in ["zh-CN", "en"] {
    run_case(() => {
      let d = dashboard(browser, lang)
      defer @async.protect_from_cancel(() => d.close())
      let page = d.page
      page.set_viewport_size(width=320, height=844)
      let intent = @js.from_entries([
        ("owner", @js.any("boot-1")),
        ("operation", @js.any("review-1")),
        ("target", @js.any(role)),
        ("epoch", @js.any("9")),
      ])
      let writes = []
      let queries = []
      ignore(
        page.route(
          "**/api/v1/service/restart",
          route => respond(route, @js.from_entries([("status", @js.any(503))])),
          on_error=e => d.errors.push(e),
        ),
      )
      let other = if role == "manager" { "network" } else { "manager" }
      ignore(
        page.route(
          "**/api/v1/service/" + other,
          route => respond(route, @js.from_entries([("status", @js.any(503))])),
          on_error=e => d.errors.push(e),
        ),
      )
      ignore(
        page.route(
          "**/api/v1/service/" + role,
          route => {
            if route.request().http_method() == "GET" {
              return respond(
                route,
                @js.from_entries([("json", @js.any(intent))]),
              )
            }
            writes.push(@js.any(route.request().post_data_json().unwrap()))
            d.interrupt()
            return route.abort()
          },
          on_error=e => d.errors.push(e),
        ),
      )
      ignore(
        page.route(
          "**/api/v1/service/" + role + "/result",
          route => {
            queries.push(@js.any(route.request().post_data_json().unwrap()))
            if queries.length() == 1 {
              return route.abort()
            }
            d.reconnect()
            return respond(
              route,
              @js.from_entries([
                ("status", @js.any(202)),
                (
                  "headers",
                  @js.from_entries([
                    ("X-OpenLepus-Code", @js.any("service_restart_done")),
                  ]),
                ),
                (
                  "body",
                  @js.any(
                    if lang == "en" {
                      "Service restarted."
                    } else {
                      "服务已重启"
                    },
                  ),
                ),
              ]),
            )
          },
          on_error=e => d.errors.push(e),
        ),
      )
      page.locator("#diagnostics summary").click()
      page.locator("#service-restart-refresh").click()
      page.locator("#service-restart-" + role + ":enabled").click()
      assert_true(page.locator("#service-restart-dns").is_disabled())
      assert_true(inspect_page(page, "fits").cast())
      page.locator("#service-restart-confirm").click()
      page
      .locator("#service-restart-feedback")
      .filter(has_text=if lang == "en" { "restarted" } else { "已重启" })
      .wait_for()
      same(vector(writes), items([@js.any(intent)]))
      same(vector(queries), items([@js.any(intent), @js.any(intent)]))
      assert_true(page.locator("#service-restart-" + role).is_disabled())
    })
  }
}

///|
async test "network recovery checks the original result and never resends the command" {
  let role = "network"
  browser_slot.acquire()
  defer browser_slot.release()
  let browser = @pw.driver().chromium().launch(channel="chrome")
  defer @async.protect_from_cancel(() => browser.close())
  for lang in ["zh-CN", "en"] {
    run_case(() => {
      let d = dashboard(browser, lang)
      defer @async.protect_from_cancel(() => d.close())
      let page = d.page
      page.set_viewport_size(width=320, height=844)
      let intent = @js.from_entries([
        ("owner", @js.any("boot-1")),
        ("operation", @js.any("review-1")),
        ("target", @js.any(role)),
        ("epoch", @js.any("9")),
      ])
      let writes = []
      let queries = []
      ignore(
        page.route(
          "**/api/v1/service/restart",
          route => respond(route, @js.from_entries([("status", @js.any(503))])),
          on_error=e => d.errors.push(e),
        ),
      )
      let other = if role == "manager" { "network" } else { "manager" }
      ignore(
        page.route(
          "**/api/v1/service/" + other,
          route => respond(route, @js.from_entries([("status", @js.any(503))])),
          on_error=e => d.errors.push(e),
        ),
      )
      ignore(
        page.route(
          "**/api/v1/service/" + role,
          route => {
            if route.request().http_method() == "GET" {
              return respond(
                route,
                @js.from_entries([("json", @js.any(intent))]),
              )
            }
            writes.push(@js.any(route.request().post_data_json().unwrap()))
            d.interrupt()
            return route.abort()
          },
          on_error=e => d.errors.push(e),
        ),
      )
      ignore(
        page.route(
          "**/api/v1/service/" + role + "/result",
          route => {
            queries.push(@js.any(route.request().post_data_json().unwrap()))
            if queries.length() == 1 {
              return route.abort()
            }
            d.reconnect()
            return respond(
              route,
              @js.from_entries([
                ("status", @js.any(202)),
                (
                  "headers",
                  @js.from_entries([
                    ("X-OpenLepus-Code", @js.any("service_restart_done")),
                  ]),
                ),
                (
                  "body",
                  @js.any(
                    if lang == "en" {
                      "Service restarted."
                    } else {
                      "服务已重启"
                    },
                  ),
                ),
              ]),
            )
          },
          on_error=e => d.errors.push(e),
        ),
      )
      page.locator("#diagnostics summary").click()
      page.locator("#service-restart-refresh").click()
      page.locator("#service-restart-" + role + ":enabled").click()
      assert_true(page.locator("#service-restart-dns").is_disabled())
      assert_true(inspect_page(page, "fits").cast())
      page.locator("#service-restart-confirm").click()
      page
      .locator("#service-restart-feedback")
      .filter(has_text=if lang == "en" { "restarted" } else { "已重启" })
      .wait_for()
      same(vector(writes), items([@js.any(intent)]))
      same(vector(queries), items([@js.any(intent), @js.any(intent)]))
      assert_true(page.locator("#service-restart-" + role).is_disabled())
    })
  }
}

///|
async test "diagnosis and restart require fresh evidence from the device" {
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
      let network = d.network
      let restart = page.locator("#show-restart")
      assert_true(restart.is_disabled())
      let session = "e75c80ef-8dd5-4356-956b-9506210a909e"
      network["boot_session"] = @js.any(session)
      network["storage"] = @js.from_entries([
        ("wired", @js.any("ready")),
        ("wireless", @js.any("ready")),
      ])
      network["health"] = items([
        @js.from_entries([
          ("service", @js.any("LanDhcpDns")),
          ("condition", @js.any("Ready")),
          ("at", @js.any("99")),
          ("repairs", @js.any("0")),
        ]),
        @js.from_entries([
          ("service", @js.any("Forwarding")),
          ("condition", @js.any("Ready")),
          ("at", @js.any("83")),
          ("repairs", @js.any("0")),
        ]),
      ])
      network["evidence"]["gateway_ping"]["result"] = @js.any("NoReply")
      network["online"] = @js.any(false)
      d.push()
      let diagnostics = page.locator("#diagnostics")
      let alert = page.locator("#diagnostic-alert")
      alert.filter(has_text="WAN").wait_for()
      assert_true(diagnostics.get_attribute("open") is None)
      page.locator("#diagnostics summary").click()
      let advice = page.locator("#diagnostic-advice")
      advice
      .filter(has_text=if en { "WAN cable" } else { "WAN 接线" })
      .wait_for()
      same(
        page.locator("#age-local_dns").text_content().unwrap_or(""),
        if en {
          "1 s ago"
        } else {
          "1 秒前"
        },
      )
      same(
        page.locator("#check-upstream_dns").text_content().unwrap_or(""),
        if en {
          "Unknown"
        } else {
          "状态未知"
        },
      )
      same(
        page.locator("#age-upstream_dns").text_content().unwrap_or(""),
        if en {
          "Time unknown"
        } else {
          "观测时间未知"
        },
      )
      same(
        page.locator("#age-forwarding").text_content().unwrap_or(""),
        if en {
          "17 s ago"
        } else {
          "17 秒前"
        },
      )
      assert_true(!diagnostics.inner_text().contains(session))
      assert_true(
        !diagnostics
        .inner_text()
        .contains(network["wireless"]["ssid"].to_string()),
      )
      matches(diagnostics.inner_text(), "Web Rescue")
      page.locator("#wifi-toggle").click()
      let draft = page.locator("#wifi-ssid")
      draft.fill("Unsubmitted")
      network["evidence"]["gateway_ping"]["result"] = @js.any("Reply")
      network["online"] = @js.any(true)
      d.push()
      alert.wait_for(state=Hidden)
      same(advice.text_content().unwrap_or(""), "")
      assert_true(page.locator("#diagnostics[open]").is_visible())
      same(draft.input_value(), "Unsubmitted")
      assert_true(
        @js.any(
          draft.evaluate_full(
            Function(element_probe),
            arg=@pw.JsValue::from_string("focused"),
          ),
        ).cast(),
      )
      d.tick(106)
      page.locator("#age-local_dns[data-state=expired]").wait_for()
      same(
        page.locator("#check-forwarding").text_content().unwrap_or(""),
        if en {
          "Ready"
        } else {
          "就绪"
        },
      )
      same(advice.text_content().unwrap_or(""), "")
      network["evidence"]["sampled_at"] = @js.any("106")
      network["storage"]["wired"] = @js.any("sync_pending")
      d.push()
      advice
      .filter(has_text=if en { "powered on" } else { "保持通电" })
      .wait_for()
      matches(
        alert.text_content().unwrap_or(""),
        if en {
          "storage"
        } else {
          "存储"
        },
      )
      assert_true(restart.is_disabled())
      network["storage"]["wired"] = @js.any("ready")
      d.push()
      alert.wait_for(state=Hidden)
      page.locator("#open-system").click()
      assert_true(
        @js.any(
          page
          .locator("#update-editor")
          .evaluate_full(
            Function(element_probe),
            arg=@pw.JsValue::from_string("focused"),
          ),
        ).cast(),
      )
      same(@js.new(@js.global_this()["URL"], [@js.any(page.url())])["hash"], "")
      restart.click()
      let cancel = page.locator("#cancel-restart")
      assert_true(
        @js.any(
          cancel.evaluate_full(
            Function(element_probe),
            arg=@pw.JsValue::from_string("focused"),
          ),
        ).cast(),
      )
      for width in [320, 390, 800, 1240] {
        for color_scheme in ["dark", "light"] {
          page.set_viewport_size(width~, height=844)
          page.emulate_media(color_scheme=theme_of(color_scheme))
          assert_true(inspect_page(page, "fits").cast())
        }
      }
      cancel.click()
      assert_true(
        @js.any(
          restart.evaluate_full(
            Function(element_probe),
            arg=@pw.JsValue::from_string("focused"),
          ),
        ).cast(),
      )
      restart.click()
      d.push(
        changes=@js.from_entries([
          (
            "system.maintenance",
            items([
              @js.any("Writing"),
              @js.from_entries([("percent", @js.any(17))]),
            ]),
          ),
        ]),
      )
      page.locator("#restart-form").wait_for(state=Hidden)
      assert_true(restart.is_disabled())
      d.push(
        changes=@js.from_entries([("system.maintenance", @js.any("Idle"))]),
      )
      restart.click()
      let denied = if en {
        "Another operation is in progress."
      } else {
        "有操作正在进行"
      }
      ignore(
        page.route(
          "**/api/v1/restart",
          route => {
            respond(
              route,
              @js.from_entries([
                ("status", @js.any(409)),
                (
                  "headers",
                  @js.from_entries([("X-OpenLepus-Code", @js.any("busy"))]),
                ),
                ("body", @js.any(denied)),
              ]),
            )
          },
          times=1,
          on_error=e => d.errors.push(e),
        ),
      )
      page.locator("#do-restart").click()
      page
      .locator("#restart-result[data-state=rejected]")
      .filter(has_text=denied)
      .wait_for()
      restart.click()
      let requests = []
      let mut released = false

      ignore(
        page.route(
          "**/api/v1/restart",
          route => {
            requests.push(@js.any(route.request().post_data_json().unwrap()))
            until(() => released)
            return route.abort()
          },
          times=1,
          on_error=e => d.errors.push(e),
        ),
      )
      page.locator("#do-restart").click()
      page.locator("#restart-result[data-state=submitting]").wait_for()
      assert_true(restart.is_disabled())
      released = true
      let pending = page.locator("#restart-result[data-state=waiting]")
      pending.wait_for()
      d.interrupt()
      page.locator("#status[data-state=stale]").wait_for()
      same(
        page.locator("#check-forwarding").text_content().unwrap_or(""),
        if en {
          "Unknown"
        } else {
          "状态未知"
        },
      )
      d.reconnect()
      page.locator("#status[data-state=fresh]").wait_for()
      assert_true(
        pending.is_visible(),
        msg="a new manager connection is not a reboot",
      )
      assert_true(restart.is_disabled())
      network["controller"] = @js.any("Stale")
      network["boot_session"] = @js.any("36d86158-a9a1-427a-b8b5-165c44722200")
      d.push()
      page.locator("#controller[data-state=stale]").wait_for()
      assert_true(pending.is_visible())
      network["controller"] = @js.any("Current")
      d.reconnect()
      page.locator("#restart-result[data-state=observed]").wait_for()
      assert_true(restart.is_enabled())
      assert_true(page.locator("#diagnostics[open]").is_visible())
      same(draft.input_value(), "Unsubmitted")
      same(
        vector(requests),
        items([@js.from_entries([("restart", @js.any(session))])]),
      )
      d.interrupt()
      page.locator("#status[data-state=\"stale\"]").wait_for(state=Attached)
      let observed = page.locator("#restart-result[data-state=observed]")
      assert_true(observed.is_visible())
      assert_true(restart.is_disabled())
      d.reconnect()
      page.locator("#status[data-state=\"fresh\"]").wait_for(state=Attached)
      assert_true(observed.is_visible())
      same(
        vector(requests),
        items([@js.from_entries([("restart", @js.any(session))])]),
      )
      network["boot_session"] = @js.any(session)
      d.reconnect()
      page.locator("#restart-result[data-state=new-boot]").wait_for()
      matches(
        page.locator("#restart-result").text_content().unwrap_or(""),
        if en {
          "New boot"
        } else {
          "新的系统启动"
        },
      )
      page.clock().install()
      ignore(
        page.route(
          "**/api/v1/restart",
          route => {
            respond(
              route,
              @js.from_entries([
                ("status", @js.any(202)),
                (
                  "headers",
                  @js.from_entries([("X-OpenLepus-Code", @js.any("restarting"))]),
                ),
                ("body", @js.any("accepted")),
              ]),
            )
          },
          times=1,
          on_error=e => d.errors.push(e),
        ),
      )
      restart.click()
      page.locator("#do-restart").click()
      pending.wait_for()
      page.clock().fast_forward(181000)
      page.locator("#restart-result[data-state=unknown]").wait_for()
      same(
        vector(requests),
        items([@js.from_entries([("restart", @js.any(session))])]),
      )
    })
  }
}

///|
async test "reset confirmation keeps a keyboard path back without submitting a draft" {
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
      network["boot_session"] = @js.any("e75c80ef-8dd5-4356-956b-9506210a909e")
      network["storage"] = @js.from_entries([
        ("wired", @js.any("ready")),
        ("wireless", @js.any("ready")),
      ])
      d.push()
      page.locator("#update-toggle").press("Enter")
      let show = page.locator("#show-reset")
      let input = page.locator("#reset-text")
      let cancel = page.locator("#cancel-reset")
      let requests = []
      ignore(
        page.route(
          "**/api/v1/reset",
          route => {
            requests.push(route.request().post_data())
            return route.abort()
          },
          on_error=e => d.errors.push(e),
        ),
      )
      for width in [320, 390, 800, 1280] {
        for color_scheme in ["dark", "light"] {
          page.set_viewport_size(width~, height=844)
          page.emulate_media(color_scheme=theme_of(color_scheme))
          show.press("Enter")
          assert_true(
            @js.any(
              input.evaluate_full(
                Function(element_probe),
                arg=@pw.JsValue::from_string("focused"),
              ),
            ).cast(),
          )
          input.fill("RES")
          let y = inspect_page(page, "scrollY")
          d.push(changes=@js.from_entries([("system.uptime", @js.any("101"))]))
          d.interrupt()
          page.locator("#status[data-state=stale]").wait_for()
          assert_true(page.locator("#do-reset").is_disabled())
          d.reconnect()
          page.locator("#status[data-state=fresh]").wait_for()
          same(input.input_value(), "RES")
          assert_true(
            @js.any(
              input.evaluate_full(
                Function(element_probe),
                arg=@pw.JsValue::from_string("focused"),
              ),
            ).cast(),
          )
          same(inspect_page(page, "scrollY"), y)
          assert_true(inspect_page(page, "fits").cast())
          assert_true(
            @js.any(
              input.evaluate_full(
                Function(element_probe),
                arg=@pw.JsValue::from_string("tall"),
              ),
            ).cast(),
          )
          cancel.press("Enter")
          page.locator("#reset-form").wait_for(state=Hidden)
          assert_true(
            @js.any(
              show.evaluate_full(
                Function(element_probe),
                arg=@pw.JsValue::from_string("focused"),
              ),
            ).cast(),
          )
          same(input.input_value(), "")
        }
      }
      same(
        vector(requests),
        items([]),
        msg="opening, editing, reconnecting and cancelling never reset the device",
      )
    })
  }
}

///|
async test "kernel network tables use one bounded snapshot and clear stale rows" {
  browser_slot.acquire()
  defer browser_slot.release()
  let browser = @pw.driver().chromium().launch(channel="chrome")
  defer @async.protect_from_cancel(() => browser.close())
  for lang in ["zh-CN", "en"] {
    run_case(() => {
      let d = dashboard(browser, lang)
      defer @async.protect_from_cancel(() => d.close())
      let page = d.page
      let en = lang == "en"
      page.set_viewport_size(width=320, height=844)
      let rows = page.locator("#table-rows")
      let status = page.locator("#table-status")
      let next = page.locator("#table-next")
      let previous = page.locator("#table-previous")
      let mut requests = 0
      let results = @js.from_entries([
        (
          "links",
          @js.from_entries([
            ("table", @js.any("Links")),
            (
              "rows",
              items(
                Array::makei(33, i => {
                  items([
                    @js.any("Link"),
                    @js.from_entries([
                      ("index", @js.any(i + 1)),
                      (
                        "name",
                        @js.any(
                          if i != 0 {
                            "eth" + i.to_string()
                          } else {
                            "<b>lo</b>"
                          },
                        ),
                      ),
                      ("flags", @js.any(1)),
                    ]),
                  ])
                }),
              ),
            ),
          ]),
        ),
        (
          "addresses",
          @js.from_entries([
            ("table", @js.any("Addresses")),
            (
              "rows",
              items([
                items([
                  @js.any("Address"),
                  @js.from_entries([
                    ("index", @js.any(2)),
                    ("family", @js.any(10)),
                    ("address", @js.any("2001:db8::1")),
                    ("prefix", @js.any(64)),
                    ("scope", @js.any(0)),
                  ]),
                ]),
              ]),
            ),
          ]),
        ),
        (
          "routes",
          @js.from_entries([
            ("table", @js.any("Routes")),
            (
              "rows",
              items([
                items([
                  @js.any("Route"),
                  @js.from_entries([
                    ("family", @js.any(2)),
                    ("prefix", @js.any(0)),
                    ("gateway", @js.any("192.0.2.1")),
                    ("table", @js.any(88)),
                    ("kind", @js.any(1)),
                  ]),
                ]),
              ]),
            ),
          ]),
        ),
        (
          "neighbors",
          @js.from_entries([
            ("table", @js.any("Neighbors")),
            ("rows", items([])),
          ]),
        ),
      ])
      ignore(
        page.route(
          "**/api/v1/network/*",
          route => {
            requests += 1
            let json = results[route
              .request()
              .url()
              .split("/")
              .to_array()
              .last()
              .unwrap()
              .to_owned()]
            return respond(
              route,
              if !@js.is_nullish(json) {
                @js.from_entries([("json", @js.any(json))])
              } else {
                @js.from_entries([
                  ("status", @js.any(503)),
                  ("body", @js.any("")),
                ])
              },
            )
          },
          on_error=e => d.errors.push(e),
        ),
      )
      page.locator("#diagnostics summary").click()
      same(requests, 0)
      let links = page.locator("#table-links")
      same(links.inner_text(), if en { "Interfaces" } else { "网络接口" })
      assert_true(links.bounding_box().unwrap().height() >= 44)
      links.click()
      status.filter(has_text="1–32 / 33").wait_for()
      same(rows.locator("tbody tr").count(), 32)
      same(rows.locator("b").count(), 0)
      same(
        rows
        .locator("tbody tr")
        .first()
        .locator("td")
        .nth(1)
        .text_content()
        .unwrap_or(""),
        "<b>lo</b>",
      )
      let offset = @js.any(
        rows.evaluate_full(
          Function(element_probe),
          arg=@pw.JsValue::from_string("rememberRow"),
        ),
      )
      assert_true(number(offset) > 0.0)
      page.locator("#language").click()
      same(
        rows.locator("table").get_attribute("aria-label").unwrap_or(""),
        if en {
          "网络接口"
        } else {
          "Interfaces"
        },
      )
      assert_true(
        @js.any(
          rows.evaluate_full(
            Function(element_probe),
            arg=@pw.JsValue::from_string("sameRow"),
          ),
        ).cast(),
      )
      same(
        @js.any(
          rows.evaluate_full(
            Function(element_probe),
            arg=@pw.JsValue::from_string("scrollTop"),
          ),
        ),
        offset,
      )
      page.locator("#language").click()
      same(requests, 1)
      next.click()
      rows.filter(has_text="eth32").wait_for()
      same(rows.locator("tbody tr").count(), 1)
      assert_true(next.is_disabled())
      previous.click()
      same(requests, 1)
      page.locator("#table-addresses").click()
      rows.filter(has_text="2001:db8::1/64").wait_for()
      assert_true(!next.is_visible())
      page.locator("#table-routes").click()
      rows.filter(has_text="192.0.2.1").wait_for()
      same(rows.locator("td").first().text_content().unwrap_or(""), "88")
      assert_true(inspect_page(page, "fits").cast())
      assert_true(
        @js.any(
          rows.evaluate_full(
            Function(element_probe),
            arg=@pw.JsValue::from_string("scrollableTable"),
          ),
        ).cast(),
      )
      page.locator("#table-neighbors").click()
      status
      .filter(has_text=if en { "No entries" } else { "没有条目" })
      .wait_for()
      for
        bad in [
          @js.null(),
          results["routes"],
          @js.from_entries([
            ("table", @js.any("Links")),
            ("rows", @js.any(results["routes"]["rows"])),
          ]),
        ] {
        links.click()
        rows.filter(has_text="eth1").wait_for()
        let good = results["links"]
        results["links"] = @js.any(bad)
        links.click()
        status
        .filter(
          has_text=if en { "Reading unavailable" } else { "暂时无法读取" },
        )
        .wait_for()
        same(rows.text_content().unwrap_or(""), "")
        results["links"] = @js.any(good)
      }
    })
  }
}

///|
async test "a live connection can carry stale controller readings" {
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
      let warning = page.locator("#service-health")
      network["health"] = items([
        @js.from_entries([
          ("service", @js.any("LanDhcpDns")),
          ("condition", @js.any("Ready")),
          ("at", @js.any("100")),
          ("repairs", @js.any("0")),
        ]),
      ])
      d.tick(105)
      page.locator("#wan-link[data-state=up]").wait_for()
      same(warning.text_content().unwrap_or(""), "")
      d.tick(106)
      warning
      .filter(
        has_text=if lang == "en" {
          "last check for Wired DHCP and DNS is stale"
        } else {
          "有线 DHCP 和 DNS 的检查结果已过期"
        },
      )
      .wait_for()
      assert_true(page.locator("#apply").is_enabled())
      assert_true(page.locator("#controller").is_hidden())
      network["controller"] = @js.any("Stale")
      d.push()
      page.locator("#controller[data-state=stale]").wait_for()
      same(warning.text_content().unwrap_or(""), "")
      network["controller"] = @js.any("Current")
      network["health"]._get_by_index(0)["at"] = @js.any("106")
      d.reconnect()
      warning
      .filter(
        has_text=if lang == "en" {
          "Could not check"
        } else {
          "暂时无法确认"
        },
      )
      .wait_for()
      network["evidence"]["sampled_at"] = @js.any("106")
      d.push()
      page.locator("#apply:enabled").wait_for(state=Attached)
      warning
      .filter_full(has_text=RegExp(@pw.Regex::new("^$")))
      .wait_for(state=Attached)
    })
    run_case(() => {
      let d = dashboard(browser, lang)
      defer @async.protect_from_cancel(() => d.close())
      let page = d.page
      let network = d.network
      network["controller"] = @js.any("Stale")
      network["deadline"] = @js.any(105)
      network["wireless"]["deadline"] = @js.any(106)
      d.tick(102)
      page.locator("#controller[data-state=stale]").wait_for()
      let waiting = if lang == "en" {
        "Waiting for the controller"
      } else {
        "等待控制器"
      }
      async fn read_results() -> FixedArray[String] {
        page.locator("#result,#wifi-result").all_text_contents()
      }
      for message in read_results() {
        matches(message, waiting)
      }
      d.tick(107)
      page
      .locator("#wifi-remaining")
      .filter_full(has_text=RegExp(@pw.Regex::new("^0 ")))
      .wait_for()
      network["controller"] = @js.any("Current")
      network["deadline"] = @js.any(0)
      network["wireless"]["deadline"] = @js.any(0)
      d.reconnect()
      page.locator("#apply:enabled").wait_for()
      page.locator("#wifi-apply:enabled").wait_for()
      let ended = if lang == "en" {
        "Trial ended."
      } else {
        "试用已结束。"
      }
      same(read_results(), items([@js.any(ended), @js.any(ended)]))
      for save in [false, true] {
        let first = network["settings"]["first"]
        network["settings"]["first"] = @js.any("10.42.0.120")
        network["trial_id"] = @js.any(
          if save {
            "00000000-0000-4000-8000-000000000003"
          } else {
            "00000000-0000-4000-8000-000000000001"
          },
        )
        network["wireless"]["trial_id"] = @js.any(
          if save {
            "00000000-0000-4000-8000-000000000004"
          } else {
            "00000000-0000-4000-8000-000000000002"
          },
        )
        network["deadline"] = @js.any(if save { 127 } else { 117 })
        network["wireless"]["deadline"] = @js.any(network["deadline"])
        network["wireless"]["notice"] = @js.any("")
        d.tick(if save { 120 } else { 110 })
        page.locator("#confirm:enabled").wait_for()
        if !save {
          network["settings"]["first"] = @js.any(first)
        }
        network["deadline"] = @js.any(0)
        network["wireless"]["deadline"] = @js.any(0)
        remove_key(network, "trial_id")
        remove_key(network["wireless"], "trial_id")
        network["wireless"]["notice"] = @js.any(
          if save {
            "wifi_saved"
          } else {
            "wifi_restored"
          },
        )
        d.tick(if save { 121 } else { 117 })
        page.locator("#apply:enabled").wait_for()
        same(
          page.locator("#result").text_content().unwrap_or(""),
          if save {
            if lang == "en" {
              "Settings saved."
            } else {
              "设置已保存"
            }
          } else if lang == "en" {
            "Previous settings restored."
          } else {
            "已恢复原设置"
          },
        )
        same(
          page.locator("#wifi-result").text_content().unwrap_or(""),
          if save {
            if lang == "en" {
              "Wireless settings saved."
            } else {
              "无线设置已保存"
            }
          } else if lang == "en" {
            "Previous wireless settings restored."
          } else {
            "已恢复原无线设置"
          },
        )
      }
    })
    run_case(() => {
      let d = dashboard(browser, lang)
      defer @async.protect_from_cancel(() => d.close())
      let page = d.page
      let network = d.network
      let warning = page.locator("#controller")
      let draft = page.locator("#wifi-ssid")
      let plot = page.locator("#traffic-plot")
      let remaining = page.locator("#wired-remaining")
      network["online"] = @js.any(false)
      network["evidence"]["gateway_ping"]["result"] = @js.any("NoReply")
      d.tick(101)
      page.locator("#wan-link[data-state=down]").wait_for()
      assert_true(warning.is_hidden())
      assert_true(page.locator("#apply").is_enabled())
      network["online"] = @js.any(true)
      network["evidence"]["gateway_ping"]["result"] = @js.any("Reply")
      network["deadline"] = @js.any(108)
      d.push()
      remaining.filter_full(has_text=RegExp(@pw.Regex::new("^7 "))).wait_for()
      assert_true(page.locator("#confirm").is_disabled())
      network["trial_id"] = @js.any("00000000-0000-4000-8000-000000000005")
      d.tick(102)
      page.locator("#confirm:enabled").wait_for()
      plot.press("Home")
      page.locator("#wifi-toggle").click()
      let password = page.locator("#wifi-password")
      password.fill("temporary draft")
      draft.fill("Draft")
      let position = @js.any(
        draft.evaluate_full(
          Function(element_probe),
          arg=@pw.JsValue::from_string("top"),
        ),
      )
      network["controller"] = @js.any("Stale")
      network["wireless"]["ssid"] = @js.any("Unverified")
      d.tick(103)
      page.locator("#controller[data-state=stale]").wait_for()
      same(warning.get_attribute("role").unwrap_or(""), "status")
      matches(
        warning.text_content().unwrap_or(""),
        if lang == "en" {
          "controller not responding"
        } else {
          "网络控制器未响应"
        },
      )
      same(
        page.locator("#status").get_attribute("data-state").unwrap_or(""),
        "fresh",
      )
      assert_true(page.locator("#live").is_visible())
      same(
        page.locator("#wan-link").get_attribute("data-state").unwrap_or(""),
        "unknown",
      )
      same(
        page.locator("#wifi-state").get_attribute("data-state").unwrap_or(""),
        "unknown",
      )
      same(page.locator("#wan-ip").text_content().unwrap_or(""), "192.0.2.2/24")
      same(page.locator("#wifi-name").text_content().unwrap_or(""), "Example")
      assert_true(remaining.is_visible())
      matches(remaining.text_content().unwrap_or(""), "^5 ")
      matches(
        page.locator("#result").text_content().unwrap_or(""),
        if lang == "en" {
          "Waiting for the controller"
        } else {
          "等待控制器"
        },
      )
      for
        id in [
          "apply", "confirm", "wifi-apply", "wifi-confirm", "install", "bundle",
          "show-reset", "do-reset", "accept",
        ] {
        assert_true(page.locator("#" + id).is_disabled(), msg=id)
      }
      assert_true(
        @js.any(
          draft.evaluate_full(
            Function(element_probe),
            arg=@pw.JsValue::from_string("focused"),
          ),
        ).cast(),
      )
      same(draft.input_value(), "Draft")
      same(password.input_value(), "temporary draft")
      same(
        @js.any(
          draft.evaluate_full(
            Function(element_probe),
            arg=@pw.JsValue::from_string("top"),
          ),
        ),
        position,
      )
      same(page.locator("#download-rate").text_content().unwrap_or(""), "1.00")
      plot.press("Escape")
      same(page.locator("#download-rate").text_content().unwrap_or(""), "3.00")
      d.interrupt()
      page.locator("#status[data-state=stale]").wait_for()
      assert_true(warning.is_hidden())
      d.reconnect()
      warning.wait_for()
      assert_true(page.locator("#confirm").is_disabled())
      remove_key(network, "controller")
      network["wireless"]["ssid"] = @js.any("Example")
      d.tick(104)
      page.locator("#controller[data-state=unknown]").wait_for()
      matches(
        warning.text_content().unwrap_or(""),
        if lang == "en" {
          "status unknown"
        } else {
          "无法确认"
        },
      )
      assert_true(page.locator("#confirm").is_disabled())
      network["controller"] = @js.any("Current")
      d.push()
      until(() => d.refresh)
      assert_true(page.locator("#confirm").is_disabled())
      d.reconnect()
      page.locator("#confirm:enabled").wait_for()
      assert_true(warning.is_hidden())
      matches(remaining.text_content().unwrap_or(""), "^4 ")
      same(draft.input_value(), "Draft")
      same(password.input_value(), "temporary draft")
      same(
        page.locator("#wan-link").get_attribute("data-state").unwrap_or(""),
        "up",
      )
      network["controller"] = @js.any("Stale")
      d.tick(108)
      page.locator("#controller[data-state=stale]").wait_for()
      matches(remaining.text_content().unwrap_or(""), "^0 ")
      network["controller"] = @js.any("Current")
      d.reconnect()
      warning.wait_for(state=Hidden)
      assert_true(page.locator("#confirm").is_disabled())
      assert_true(page.locator("#apply").is_disabled())
      network["deadline"] = @js.any(0)
      remove_key(network, "trial_id")
      d.push()
      page.locator("#apply:enabled").wait_for()
      assert_true(remaining.is_hidden())
      same(
        page.locator("#result").text_content().unwrap_or(""),
        if lang == "en" {
          "Trial ended."
        } else {
          "试用已结束。"
        },
      )
      network["trial"] = @js.any(true)
      d.push(changes=@js.from_entries([("system.uptime", @js.any("40"))]))
      page.locator("#accept:enabled").wait_for()
      network["controller"] = @js.any("Stale")
      d.push()
      warning.wait_for()
      assert_true(page.locator("#accept").is_disabled())
      for theme in ["dark", "light"] {
        page.emulate_media(color_scheme=theme_of(theme))
        page.locator("html[data-theme=" + theme + "]").wait_for()
        for width in [320, 390, 800, 1280] {
          page.set_viewport_size(width~, height=844)
          assert_true(
            @js.any(
              warning.evaluate_full(
                Function(element_probe),
                arg=@pw.JsValue::from_string("fitsEditor"),
              ),
            ).cast(),
          )
        }
      }
      network["controller"] = @js.any("Current")
      d.reconnect()
      page.locator("#accept:enabled").wait_for()
    })
  }
  run_case(() => {
    let d = dashboard(browser, "en")
    defer @async.protect_from_cancel(() => d.close())
    let page = d.page
    let network = d.network
    network["wireless"]["ssid"] = @js.any("منزل-Lab 5G")
    d.tick(100)
    page
    .locator("#wifi-name")
    .filter(has_text=network["wireless"]["ssid"].to_string())
    .wait_for()
    network["controller"] = @js.any("Stale")
    network["leases"] = items([
      @js.from_entries([
        ("name", @js.any("منزل-Lab 5G")),
        ("address", @js.any("10.42.0.1")),
        ("mac", @js.any("02:00:00:00:01:02")),
        ("expires", @js.any("500")),
      ]),
    ])
    d.tick(101)
    page.locator("#controller[data-state=stale]").wait_for()
    for theme in ["dark", "light"] {
      page.emulate_media(color_scheme=theme_of(theme))
      page.locator("html[data-theme=" + theme + "]").wait_for()
      for width in [320, 390, 800, 1280] {
        page.set_viewport_size(width~, height=844)
        for dir in ["ltr", "rtl"] {
          let fits = inspect_page(page, "expanded", arg=@js.any(dir))
          assert_true(
            fits.cast(),
            msg=theme + " " + dir + " " + width.to_string(),
          )
        }
      }
    }
  })
}

///|
async test "phone layout, live inspection, trials and independent drafts" {
  browser_slot.acquire()
  defer browser_slot.release()
  let browser = @pw.driver().chromium().launch(channel="chrome")
  defer @async.protect_from_cancel(() => browser.close())
  run_case(() => {
    let d = dashboard(browser, "zh-CN")
    defer @async.protect_from_cancel(() => d.close())
    let page = d.page
    d.tick(101)
    d.tick(102)
    let plot = page.locator("#traffic-plot[data-points='2']")
    let box = plot.bounding_box().unwrap()
    let x = box.x() + box.width() / 2.0
    let y = box.y() + box.height() * 0.8
    let touch = page.context().new_cdp_session(Page(page))
    ignore(
      touch.send(
        "Input.dispatchTouchEvent",
        params=as_value(
          @js.from_entries([
            ("type", @js.any("touchStart")),
            (
              "touchPoints",
              items([@js.from_entries([("x", @js.any(x)), ("y", @js.any(y))])]),
            ),
          ]),
        ),
      ),
    )
    for distance = 12; distance <= 108; distance = distance + 12 {
      ignore(
        touch.send(
          "Input.dispatchTouchEvent",
          params=as_value(
            @js.from_entries([
              ("type", @js.any("touchMove")),
              (
                "touchPoints",
                items([
                  @js.from_entries([
                    ("x", @js.any(x)),
                    ("y", @js.any(y - distance.to_double())),
                  ]),
                ]),
              ),
            ]),
          ),
        ),
      )
    }
    ignore(
      touch.send(
        "Input.dispatchTouchEvent",
        params=as_value(
          @js.from_entries([
            ("type", @js.any("touchEnd")),
            ("touchPoints", items([])),
          ]),
        ),
      ),
    )
    wait_page(page, "scrolled")
    different(
      page.locator("#traffic-pause").get_attribute("data-state").unwrap_or(""),
      "held",
    )
  })
  for lang in ["zh-CN", "en"] {
    run_case(() => {
      let fixed_time = 1767226859000L
      let d = dashboard(browser, lang, fixed_time~)
      defer @async.protect_from_cancel(() => d.close())
      let page = d.page
      let network = d.network
      let en = lang == "en"
      let plot = page.get_by_role(
        Slider,
        name=if en { "Inspect traffic samples" } else { "查看流量采样" },
        exact=true,
      )
      let when = page.locator("#traffic-when")
      async fn readout(time : String, value : String) -> Unit {
        let reading = if en {
          "Download " + value.to_string() + " Mbit/s · Upload 0 bit/s"
        } else {
          "下载 " + value.to_string() + " Mbit/s · 上传 0 bit/s"
        }
        same(
          plot.get_attribute("aria-valuetext").unwrap_or(""),
          time + " · " + reading,
        )
      }
      let rate = page.locator("#download-rate")
      same(rate.text_content().unwrap_or(""), "—")
      assert_true(page.locator("#traffic-pause").is_disabled())
      network["leases"] = items(
        Array::makei(6, i => {
          @js.from_entries([
            (
              "name",
              @js.any(
                if i != 0 {
                  "device-" + i.to_string()
                } else {
                  "<office>" + "x".repeat(48)
                },
              ),
            ),
            ("address", @js.any("10.42.0." + (110 + i).to_string())),
            ("mac", @js.any("02:00:00:00:00:0" + i.to_string())),
            ("expires", @js.any("4700")),
          ])
        }),
      )
      d.tick(101)
      page.locator("#traffic-plot[data-points='1']").wait_for()
      page.clock().set_fixed_time(fixed_time + 1000)
      d.tick(102)
      page.locator("#traffic-plot[data-points='2']").wait_for()
      readout("08:21:00", "2.00")
      same(when.text_content().unwrap_or(""), if en { "Now" } else { "现在" })
      same(rate.text_content().unwrap_or(""), "2.00")
      same(page.locator("#upload-rate").text_content().unwrap_or(""), "0")
      same(page.locator("#leases li:visible").count(), 3)
      same(page.locator("#leases office").count(), 0)
      page.locator("#lease-toggle").tap()
      same(page.locator("#leases li:visible").count(), 6)
      page.locator("#lease-toggle").tap()
      for width in [320, 375, 390, 550, 800, 801, 1024, 1280] {
        page.set_viewport_size(width~, height=844)
        let ok = inspect_page(page, "phone")
        assert_true(ok.cast(), msg="Layout at " + width.to_string() + "px")
      }
      page.set_viewport_size(width=390, height=844)
      page.emulate_media(color_scheme=theme_of("dark"))
      page.locator("html[data-theme=dark]").wait_for()
      page.emulate_media(color_scheme=theme_of("light"))
      page.locator("html[data-theme=light]").wait_for()
      page.locator("#theme").tap()
      page.emulate_media(color_scheme=theme_of("dark"))
      page.emulate_media(color_scheme=theme_of("light"))
      same(
        page.locator("html").get_attribute("data-theme").unwrap_or(""),
        "dark",
      )
      plot.tap(position=@pw.LocatorTapOptionPosition::new(x=1.0, y=30.0))
      same(rate.text_content().unwrap_or(""), "1.00")
      readout("08:20:59", "1.00")
      same(
        when.text_content().unwrap_or(""),
        if en {
          "Paused · 08:20:59"
        } else {
          "已暂停 · 08:20:59"
        },
      )
      let frozen = page
        .locator("#download-line")
        .get_attribute("d")
        .unwrap_or("")
      fn disclosure(button : String, section : String) -> @pw.Locator {
        page.get_by_role(Button, name=button + " " + section, exact=true)
      }
      let wireless = if lang == "en" { "Wireless" } else { "无线网络" }
      disclosure(if lang == "en" { "Settings" } else { "设置" }, wireless).tap()
      assert_true(
        disclosure(if lang == "en" { "Collapse" } else { "收起" }, wireless).is_visible(),
      )
      let draft = page.locator("#wifi-ssid")
      assert_true(
        @js.any(
          draft.evaluate_full(
            Function(element_probe),
            arg=@pw.JsValue::from_string("bottomVisible"),
          ),
        ).cast(),
      )
      draft.fill("Unsubmitted")
      let cell = page.locator("#leases strong").first().element_handle()
      network["deadline"] = @js.any(130)
      network["trial_id"] = @js.any("00000000-0000-4000-8000-000000000006")
      page.clock().set_fixed_time(fixed_time + 2000)
      d.tick(103)
      page.locator("#wired-review").wait_for()
      matches(
        page.locator("#wired-remaining").text_content().unwrap_or(""),
        "^27 ",
      )
      same(draft.input_value(), "Unsubmitted")
      assert_true(
        @js.any(
          draft.evaluate_full(
            Function(element_probe),
            arg=@pw.JsValue::from_string("focused"),
          ),
        ).cast(),
      )
      assert_true(
        @js.any(
          cell.evaluate_full(
            Function(element_probe),
            arg=@pw.JsValue::from_string("isConnected"),
          ),
        ).cast(),
      )
      same(rate.text_content().unwrap_or(""), "1.00")
      readout("08:20:59", "1.00")
      same(
        page.locator("#download-line").get_attribute("d").unwrap_or(""),
        frozen,
      )
      plot.press("End")
      same(rate.text_content().unwrap_or(""), "2.00")
      plot.press("Escape")
      same(rate.text_content().unwrap_or(""), "3.00")
      readout("08:21:01", "3.00")
      page.locator("#wired-review").click()
      assert_true(
        @js.any(
          page
          .locator("#confirm")
          .evaluate_full(
            Function(element_probe),
            arg=@pw.JsValue::from_string("focusedBelowStatus"),
          ),
        ).cast(),
      )
      network["deadline"] = @js.any(0)
      remove_key(network, "trial_id")
      d.push()
      page.locator("#wired-review").wait_for(state=Hidden)
      page.locator("#resources summary").tap()
      page.locator("#total[data-bytes]").wait_for()
      assert_true(d.topics.contains("system.memory"))
      page.locator("#resources summary").tap()
      until(() => d.memory_removed)
      page.locator("#wifi-ssid").focus()
      assert_true(!d.topics.contains("system.memory"))
      same(plot.get_attribute("data-points").unwrap_or(""), "3")
      d.push(
        changes=@js.from_entries([
          (
            "system.maintenance",
            items([
              @js.any("Writing"),
              @js.from_entries([("percent", @js.any(35))]),
            ]),
          ),
        ]),
      )
      page.locator("#write-progress").wait_for()
      assert_true(page.locator("#wifi-apply").is_disabled())
      assert_true(
        @js.any(
          page
          .locator("#write-progress")
          .evaluate_full(
            Function(element_probe),
            arg=@pw.JsValue::from_string("visibleProgress"),
          ),
        ).cast(),
      )
      same(draft.input_value(), "Unsubmitted")
      same(plot.get_attribute("data-points").unwrap_or(""), "3")
      plot.press("Home")
      let updated = page.locator("#updated").text_content().unwrap_or("")
      d.interrupt()
      page.locator("#status[data-state=stale]").wait_for()
      same(page.locator("#updated").text_content().unwrap_or(""), updated)
      assert_true(page.locator("#live").is_hidden())
      assert_true(page.locator("#write-progress").is_hidden())
      assert_true(page.locator("#wifi-apply").is_disabled())
      same(rate.text_content().unwrap_or(""), "1.00")
      plot.press("Escape")
      same(rate.text_content().unwrap_or(""), "3.00")
      same(
        when.text_content().unwrap_or(""),
        if en {
          "Last reading"
        } else {
          "上次观测"
        },
      )
      draft.focus()
      d.reconnect()
      page.locator("#write-progress").wait_for()
      d.tick(104)
      page.locator("#traffic-plot[data-points='4']").wait_for()
      same(rate.text_content().unwrap_or(""), "4.00")
      for id in ["download-line", "upload-line", "download-area", "upload-area"] {
        let path = page.locator("#" + id).get_attribute("d").unwrap_or("")
        same(path.split("M").count() - 1, 2, msg=id)
      }
      d.push(
        changes=@js.from_entries([("system.maintenance", @js.any("Idle"))]),
      )
      page.locator("#wifi-apply:enabled").wait_for()
      assert_true(page.locator("#write-progress").is_hidden())
      same(draft.input_value(), "Unsubmitted")
      assert_true(
        @js.any(
          draft.evaluate_full(
            Function(element_probe),
            arg=@pw.JsValue::from_string("focused"),
          ),
        ).cast(),
      )
    })
  }
}

///|
async test "a trial opening its own editor waits for the history selection before confirmation" {
  browser_slot.acquire()
  defer browser_slot.release()
  let browser = @pw.driver().chromium().launch(channel="chrome")
  defer @async.protect_from_cancel(() => browser.close())
  for locale in ["en", "zh-CN"] {
    let d = dashboard(browser, locale)
    defer @async.protect_from_cancel(() => d.close())
    let page = d.page
    let network = d.network
    ignore(inspect_page(page, "hold"))
    network["trial_id"] = @js.any("00000000-0000-4000-8000-000000000007")
    network["deadline"] = @js.any(130)
    d.push()
    wait_page(page, "pending", arg=@js.any(1))
    assert_true(page.locator("#confirm").is_disabled())
    same(
      page.locator("#status").get_attribute("data-state").unwrap_or(""),
      "stale",
    )
    ignore(inspect_page(page, "releaseLast"))
    let posts = []
    ignore(
      page.route(
        "**/api/v1/confirm",
        route => {
          posts.push(@js.any(route.request().post_data_json().unwrap()))
          return respond(
            route,
            @js.from_entries([
              ("status", @js.any(202)),
              (
                "headers",
                @js.from_entries([("X-OpenLepus-Code", @js.any("saving"))]),
              ),
              ("body", @js.any("saving")),
            ]),
          )
        },
        on_error=e => d.errors.push(e),
      ),
    )
    let mut status = 0
    ignore(
      page.on_response(r => {
        if r.url().has_suffix("/api/v1/confirm") {
          status = r.status()
        }
      }),
    )
    page.locator("#confirm:enabled").click()
    until(() => status != 0)
    same(status, 202)
    same(
      items(posts),
      items([
        @js.from_entries([
          ("trial_id", @js.any(network["trial_id"])),
          ("deadline", @js.any(network["deadline"])),
        ]),
      ]),
    )
  }
}

///|
async test "reselection cannot extend write permission before a new snapshot" {
  browser_slot.acquire()
  defer browser_slot.release()
  let browser = @pw.driver().chromium().launch(channel="chrome")
  defer @async.protect_from_cancel(() => browser.close())
  let d = dashboard(browser, "en")
  defer @async.protect_from_cancel(() => d.close())
  let page = d.page
  page.clock().install()
  let apply = page.locator("#apply")
  assert_true(apply.is_enabled())
  ignore(inspect_page(page, "hold"))
  for i = 1; i <= 6; i = i + 1 {
    page.locator("#resources summary").click()
    wait_page(page, "pending", arg=@js.any(i))
    assert_true(apply.is_disabled())
    page.clock().fast_forward(900)
  }
  ignore(inspect_page(page, "releaseOlder"))
  same(
    page.locator("#status").get_attribute("data-state").unwrap_or(""),
    "stale",
  )
  assert_true(apply.is_disabled())
  ignore(inspect_page(page, "releaseLast"))
  page.locator("#apply:enabled").wait_for(state=Attached)
  same(
    page.locator("#status").get_attribute("data-state").unwrap_or(""),
    "fresh",
  )
}

///|
async test "explicit network probes preserve drafts and distinguish outcomes without replay" {
  browser_slot.acquire()
  defer browser_slot.release()
  let browser = @pw.driver().chromium().launch(channel="chrome")
  defer @async.protect_from_cancel(() => browser.close())
  for lang in ["zh-CN", "en"] {
    run_case(() => {
      let d = dashboard(browser, lang)
      defer @async.protect_from_cancel(() => d.close())
      let page = d.page
      let en = lang == "en"
      let output = page.locator("#probe-output")
      let status = page.locator("#probe-status")
      let target = page.locator("#probe-target")
      let echo = page.locator("#probe-echo")
      let mut count = 0
      let mut request = @js.null()
      let mut held = false
      let mut outcome = items([@js.any("EchoReply"), @js.any("12")])
      ignore(
        page.route(
          "**/api/v1/diagnostics/probe",
          route => {
            count += 1
            same(route.request().http_method(), "POST")
            request = @js.any(route.request().post_data_json().unwrap())
            if held {
              until(() => !held)
            }
            respond(
              route,
              @js.from_entries([
                (
                  "json",
                  @js.from_entries([
                    ("request", @js.any(request)),
                    ("outcome", @js.any(outcome)),
                  ]),
                ),
              ]),
            )
          },
          on_error=e => d.errors.push(e),
        ),
      )
      page.locator("#diagnostics summary").click()
      for width in [320, 390, 800, 1280] {
        for color_scheme in ["dark", "light"] {
          page.set_viewport_size(width~, height=844)
          page.emulate_media(color_scheme=theme_of(color_scheme))
          assert_true(
            @js.any(
              echo.evaluate_full(
                Function(element_probe),
                arg=@pw.JsValue::from_string("touchTarget"),
              ),
            ).cast(),
          )
          let controls = @js.array_from(
            @js.any(
              page
              .locator(".network-probe button")
              .evaluate_all_full(
                Function(element_probe),
                arg=@pw.JsValue::from_string("controls"),
              ),
            ),
          )
          assert_true(
            controls.all(rect => {
              (
                (
                  number(rect["width"]) >= 44.0 &&
                  number(rect["height"]) >= 44.0
                ) &&
                number(rect["left"]) >= 0.0
              ) &&
              number(rect["right"]) <= width.to_double()
            }),
            msg="probe actions retain their touch targets",
          )
          for i = 1; i < controls.length(); i = i + 1 {
            let previous = controls[i - 1]
            let current = controls[i]
            assert_true(
              number(current["left"]) - number(previous["right"]) >= 8.0 ||
              number(current["top"]) - number(previous["bottom"]) >= 8.0,
              msg="separate adjacent probe actions at " +
                lang +
                " " +
                width.to_string() +
                " " +
                color_scheme,
            )
          }
        }
      }
      page.set_viewport_size(width=320, height=844)
      target.fill("example.com")
      echo.click()
      status
      .filter(has_text=if en { "Check the address" } else { "请检查地址" })
      .wait_for()
      same(count, 0, msg="invalid echo target never leaves the browser")
      target.fill("192.0.2.1")
      echo.press("Enter")
      output
      .filter(has_text=if en { "Reply in 12 ms" } else { "用时 12 毫秒" })
      .wait_for()
      same(request, items([@js.any("Echo"), @js.any("192.0.2.1")]))
      same(target.input_value(), "192.0.2.1")
      outcome = items([@js.any("EchoNoReply")])
      echo.click()
      output
      .filter(
        has_text=if en {
          "No reply within"
        } else {
          "两秒内没有收到回复"
        },
      )
      .wait_for()

      held = true
      outcome = items([@js.any("Unavailable")])
      echo.click()
      page.locator("#probe-a:disabled").wait_for()
      target.fill("next.example")
      target.focus()
      held = false
      output
      .filter(has_text=if en { "Probe failed" } else { "探测执行失败" })
      .wait_for()
      same(target.input_value(), "next.example")
      assert_true(
        @js.any(
          target.evaluate_full(
            Function(element_probe),
            arg=@pw.JsValue::from_string("focused"),
          ),
        ).cast(),
      )
      assert_true(
        output.text_content().unwrap_or("").has_prefix("192.0.2.1\n"),
        msg="result retains its actual target",
      )

      let before = count
      d.interrupt()
      d.reconnect()
      page.wait_for_timeout(300)
      same(count, before, msg="feed reconnection never replays probes")
      outcome = items([
        @js.any("DnsAnswer"),
        @js.from_entries([
          ("resolver", @js.any("192.0.2.53")),
          ("rcode", @js.any(3)),
          ("records", items([])),
        ]),
      ])
      page.locator("#probe-resolver").fill("192.0.2.53")
      page.locator("#probe-a").click()
      output
      .filter(
        has_text=if en { "DNS response code 3" } else { "DNS 响应码 3" },
      )
      .wait_for()
      same(request._get_by_index(0), "Resolve")
      same(request._get_by_index(1)["name"], "next.example")
      same(request._get_by_index(1)["ipv6"], false)
      for
        (result, expected) in [
          (
            items([@js.any("DnsTimeout"), @js.any("192.0.2.53")]),
            if en {
              "DNS query timed out"
            } else {
              "DNS 查询超时"
            },
          ),
          (
            items([
              @js.any("DnsAnswer"),
              @js.from_entries([
                ("resolver", @js.any("192.0.2.53")),
                ("rcode", @js.any(0)),
                ("records", items([])),
              ]),
            ]),
            if en {
              "No matching DNS records"
            } else {
              "没有对应的 DNS 记录"
            },
          ),
        ] {
        outcome = result
        page.locator("#probe-a").click()
        output.filter(has_text=expected).wait_for()
      }
      outcome = items([
        @js.any("DnsAnswer"),
        @js.from_entries([
          ("resolver", @js.any("192.0.2.53")),
          ("rcode", @js.any(0)),
          (
            "records",
            items([
              @js.from_entries([
                ("owner", @js.any("<host>")),
                ("kind", items([@js.any("AAAA")])),
                ("value", @js.any("2001:db8::1")),
              ]),
            ]),
          ),
        ]),
      ])
      page.locator("#probe-aaaa").click()
      output.filter(has_text="<host> AAAA 2001:db8::1").wait_for()
      same(output.locator("host").count(), 0)
      same(request._get_by_index(1)["ipv6"], true)
      page.unroute("**/api/v1/diagnostics/probe")
      ignore(
        page.route(
          "**/api/v1/diagnostics/probe",
          route => {
            respond(
              route,
              @js.from_entries([("status", @js.any(503)), ("body", @js.any(""))]),
            )
          },
          on_error=e => d.errors.push(e),
        ),
      )
      page.locator("#probe-a").click()
      status
      .filter(has_text=if en { "Probe failed" } else { "探测执行失败" })
      .wait_for()
      same(
        output.text_content().unwrap_or(""),
        "",
        msg="failed request clears earlier answers",
      )
    })
  }
}

///|
async test "listening ports distinguish IPv4-only, empty and unavailable snapshots" {
  browser_slot.acquire()
  defer browser_slot.release()
  let browser = @pw.driver().chromium().launch(channel="chrome")
  defer @async.protect_from_cancel(() => browser.close())
  for lang in ["zh-CN", "en"] {
    run_case(() => {
      let d = dashboard(browser, lang)
      defer @async.protect_from_cancel(() => d.close())
      let page = d.page
      let en = lang == "en"
      let rows = page.locator("#listener-rows")
      let status = page.locator("#listener-status")
      let refresh = page.locator("#listener-refresh")
      let tcp = @js.from_entries([
        ("protocol", @js.any("tcp")),
        ("address", @js.any("0.0.0.0")),
        ("port", @js.any(443)),
      ])
      let udp = @js.from_entries([
        ("protocol", @js.any("udp6")),
        ("address", @js.any("2001:db8:abcd:abcd:abcd:abcd:abcd:abcd")),
        ("port", @js.any(53)),
      ])
      let mut result = @js.from_entries([
        (
          "json",
          @js.from_entries([
            ("ipv6_available", @js.any(true)),
            ("sockets", items([tcp] + Array::make(64, udp))),
          ]),
        ),
      ])
      ignore(
        page.route("**/api/v1/listeners", route => respond(route, result), on_error=e => {
          d.errors.push(e)
        }),
      )
      page.set_viewport_size(width=320, height=844)
      page.locator("#diagnostics summary").click()
      assert_true(refresh.bounding_box().unwrap().height() >= 44)
      refresh.click()
      rows.filter(has_text="TCP\t0.0.0.0:443").wait_for()
      assert_true(
        rows
        .text_content()
        .unwrap_or("")
        .contains("UDP6\t[" + udp["address"].to_string() + "]:53"),
      )
      assert_true(
        @js.any(
          rows.evaluate_full(
            Function(element_probe),
            arg=@pw.JsValue::from_string("verticalScroll"),
          ),
        ).cast(),
      )
      for
        failed in [
          @js.from_entries([("status", @js.any(503)), ("body", @js.any(""))]),
          @js.from_entries([
            (
              "json",
              @js.from_entries([
                ("ipv6_available", @js.any(false)),
                ("sockets", items([@js.any(udp)])),
              ]),
            ),
          ]),
        ] {
        result = failed
        refresh.click()
        status
        .filter(
          has_text=if en {
            "Listening ports unavailable"
          } else {
            "监听端口信息暂不可用"
          },
        )
        .wait_for()
        same(rows.text_content().unwrap_or(""), "")
      }
      result = @js.from_entries([
        (
          "json",
          @js.from_entries([
            ("ipv6_available", @js.any(false)),
            ("sockets", items([])),
          ]),
        ),
      ])
      refresh.click()
      status
      .filter(has_text=if en { "IPv4 only" } else { "仅显示 IPv4" })
      .wait_for()
      rows
      .filter(
        has_text=if en { "No listening ports" } else { "没有监听端口" },
      )
      .wait_for()
    })
  }
}

///|
async test "on-demand process snapshots distinguish missing, empty and failed readings" {
  browser_slot.acquire()
  defer browser_slot.release()
  let browser = @pw.driver().chromium().launch(channel="chrome")
  defer @async.protect_from_cancel(() => browser.close())
  for lang in ["zh-CN", "en"] {
    run_case(() => {
      let d = dashboard(browser, lang)
      defer @async.protect_from_cancel(() => d.close())
      let page = d.page
      let en = lang == "en"
      let rows = page.locator("#process-rows")
      let status = page.locator("#process-status")
      let refresh = page.locator("#process-refresh")
      let many = items(
        Array::makei(100, i => {
          @js.from_entries([
            ("pid", @js.any((i + 1).to_string())),
            ("parent", @js.any("1")),
            ("state", @js.any("S")),
            ("name", @js.any("<worker>")),
            ("rss_kib", @js.null()),
            ("role", @js.null()),
          ])
        }),
      )
      let mut result = @js.from_entries([
        ("json", @js.from_entries([("processes", @js.any(many))])),
      ])
      ignore(
        page.route("**/api/v1/processes", route => respond(route, result), on_error=e => {
          d.errors.push(e)
        }),
      )
      page.set_viewport_size(width=320, height=844)
      page.locator("#diagnostics summary").click()
      refresh.click()
      rows.filter(has_text="100\t1\t—\tS\t<worker>\t—").wait_for()
      assert_true(
        @js.any(
          rows.evaluate_full(
            Function(element_probe),
            arg=@pw.JsValue::from_string("verticalScroll"),
          ),
        ).cast(),
      )
      same(rows.locator("worker").count(), 0)
      result = @js.from_entries([
        ("status", @js.any(503)),
        ("body", @js.any("")),
      ])
      refresh.click()
      status
      .filter(
        has_text=if en {
          "Process information unavailable"
        } else {
          "进程信息暂不可用"
        },
      )
      .wait_for()
      same(rows.text_content().unwrap_or(""), "")
      result = @js.from_entries([
        ("json", @js.from_entries([("processes", items([]))])),
      ])
      refresh.click()
      rows
      .filter(
        has_text=if en {
          "No readable processes"
        } else {
          "没有可读取的进程"
        },
      )
      .wait_for()
    })
  }
}

///|
async test "filesystem space keeps reserved blocks and absent mounts distinct" {
  browser_slot.acquire()
  defer browser_slot.release()
  let browser = @pw.driver().chromium().launch(channel="chrome")
  defer @async.protect_from_cancel(() => browser.close())
  for lang in ["zh-CN", "en"] {
    run_case(() => {
      let d = dashboard(browser, lang)
      defer @async.protect_from_cancel(() => d.close())
      let page = d.page
      let en = lang == "en"
      let rows = page.locator("#space-rows")
      let refresh = page.locator("#space-refresh")
      let mut result = @js.from_entries([
        (
          "json",
          @js.from_entries([
            (
              "root",
              @js.from_entries([
                ("total_bytes", @js.any("0")),
                ("free_bytes", @js.any("0")),
                ("available_bytes", @js.any("0")),
              ]),
            ),
            (
              "state",
              @js.from_entries([
                ("total_bytes", @js.any("9007199254740993")),
                ("free_bytes", @js.any("12345")),
                ("available_bytes", @js.any("6789")),
              ]),
            ),
          ]),
        ),
      ])
      ignore(
        page.route("**/api/v1/filesystems", route => respond(route, result), on_error=e => {
          d.errors.push(e)
        }),
      )
      page.locator("#diagnostics summary").click()
      refresh.click()
      rows.filter(has_text="9,007,199,254,740,993 B").wait_for()
      let text = rows.text_content().unwrap_or("")
      assert_true(
        text.contains(if en { "Free 12,345 B" } else { "空闲 12,345 B" }),
      )
      assert_true(
        text.contains(
          if en {
            "Available to users 6,789 B"
          } else {
            "普通用户可用 6,789 B"
          },
        ),
      )
      assert_true(
        text.contains(
          if en {
            "/data · Not mounted or unavailable"
          } else {
            "/data · 未挂载或暂不可用"
          },
        ),
      )
      for width in [320, 390, 800, 1280] {
        for color_scheme in ["dark", "light"] {
          page.set_viewport_size(width~, height=844)
          page.emulate_media(color_scheme=theme_of(color_scheme))
          assert_true(
            @js.any(
              refresh.evaluate_full(
                Function(element_probe),
                arg=@pw.JsValue::from_string("touchTarget"),
              ),
            ).cast(),
          )
        }
      }
      result = @js.from_entries([
        ("status", @js.any(503)),
        ("body", @js.any("")),
      ])
      refresh.click()
      rows
      .filter(
        has_text=if en {
          "Filesystem information unavailable"
        } else {
          "容量信息暂不可用"
        },
      )
      .wait_for()
      assert_true(!rows.text_content().unwrap_or("").contains("12,345"))
    })
  }
}

///|
async test "an explicit system disk sample never claims a blank disk or authorizes a write" {
  browser_slot.acquire()
  defer browser_slot.release()
  let browser = @pw.driver().chromium().launch(channel="chrome")
  defer @async.protect_from_cancel(() => browser.close())
  for lang in ["zh-CN", "en"] {
    run_case(() => {
      let d = dashboard(browser, lang)
      defer @async.protect_from_cancel(() => d.close())
      let page = d.page
      page.set_viewport_size(width=320, height=844)
      let en = lang == "en"
      let requests = []
      ignore(inspect_page(page, "splitMedia"))
      let mut reply = @js.null()
      ignore(
        page.route(
          "**/api/v1/diagnostics/media",
          route => {
            requests.push(route.request().http_method())
            return respond(route, reply)
          },
          on_error=e => d.errors.push(e),
        ),
      )
      page.locator("#update-toggle").click()
      same(vector(requests), items([]))
      let button = page.locator("#disk-sample")
      let result = page.locator("#disk-result")
      for
        (status, body, text) in [
          (
            200,
            "recognized",
            if en {
              "images unverified"
            } else {
              "尚未验证镜像"
            },
          ),
          (
            200,
            "unverified",
            if en {
              "may still contain data"
            } else {
              "无法确认磁盘为空"
            },
          ),
          (
            200,
            "missing",
            if en {
              "No system disk"
            } else {
              "未检测到系统盘"
            },
          ),
          (
            200,
            "unsupported",
            if en {
              "Unsupported disk layout"
            } else {
              "不支持的磁盘布局"
            },
          ),
          (
            200,
            "unreadable",
            if en {
              "Disk read failed"
            } else {
              "无法读取系统盘"
            },
          ),
          (403, "private", if en { "access denied" } else { "无权读取" }),
          (200, "blank", if en { "check unavailable" } else { "暂时无法" }),
          (
            200,
            "recognized" + "x".repeat(23),
            if en {
              "check unavailable"
            } else {
              "暂时无法"
            },
          ),
        ] {
        reply = @js.from_entries([
          ("status", @js.any(status)),
          ("body", @js.any(body)),
          (
            "headers",
            @js.from_entries([
              ("Content-Length", @js.any(body.length().to_string())),
            ]),
          ),
        ])
        let count = requests.length()
        button.click()
        page.locator("#disk-sample:enabled").wait_for()
        matches(result.inner_text(), text)
        same(vector(requests[count:].to_owned()), items([@js.any("GET")]))
        assert_true(inspect_page(page, "fits").cast())
      }
    })
  }
}

///|
async test "kernel diagnostics show a bounded snapshot in both languages" {
  browser_slot.acquire()
  defer browser_slot.release()
  let browser = @pw.driver().chromium().launch(channel="chrome")
  defer @async.protect_from_cancel(() => browser.close())
  for lang in ["zh-CN", "en"] {
    run_case(() => {
      let d = dashboard(browser, lang)
      defer @async.protect_from_cancel(() => d.close())
      let page = d.page
      let en = lang == "en"
      let source = page.locator("#proc-source")
      let read_view = page.locator("#proc-read")
      let status = page.locator("#proc-status")
      let output = page.locator("#proc-output")
      let tail = page.locator("#proc-tail")
      let lines = Array::makei(50, i => {
        i.to_string() + " <entry>" + "x".repeat(100)
      })
      let requests = []
      let mut result = @js.from_entries([
        ("json", items([@js.any("Content"), @js.any(lines.join("\n") + "\n")])),
      ])
      ignore(
        page.route(
          "**/api/v1/diagnostics/proc/*",
          route => {
            requests.push(
              route
              .request()
              .url()
              .split("/")
              .to_array()
              .last()
              .unwrap()
              .to_owned(),
            )
            return respond(route, result)
          },
          on_error=e => d.errors.push(e),
        ),
      )
      page.set_viewport_size(width=320, height=844)
      page.locator("#diagnostics summary").click()
      same(source.locator("option").count(), 8)
      ignore(source.select_option("memory"))
      read_view.click()
      status.filter(has_text="/proc/meminfo").wait_for(timeout=3000)
      same(output.text_content().unwrap_or(""), lines.join("\n") + "\n")
      same(output.locator("entry").count(), 0)
      for width in [320, 390, 800, 1280] {
        for color_scheme in ["dark", "light"] {
          page.set_viewport_size(width~, height=844)
          page.emulate_media(color_scheme=theme_of(color_scheme))
          assert_true(
            @js.any(
              output.evaluate_full(
                Function(element_probe),
                arg=@pw.JsValue::from_string("verticalScroll"),
              ),
            ).cast(),
          )
          assert_true(
            @js.any(
              source.evaluate_full(
                Function(element_probe),
                arg=@pw.JsValue::from_string("tall"),
              ),
            ).cast(),
          )
        }
      }
      tail.check()
      same(
        output.text_content().unwrap_or(""),
        lines[30:].to_owned().join("\n"),
      )
      tail.uncheck()
      same(output.text_content().unwrap_or(""), lines.join("\n") + "\n")
      same(vector(requests), items([@js.any("memory")]))
      ignore(source.select_option("directory"))
      same(output.text_content().unwrap_or(""), "")
      result = @js.from_entries([
        ("json", items([@js.any("Limited"), @js.any("stat\nuptime")])),
      ])
      read_view.click()
      status.filter(has_text="256").wait_for(timeout=3000)
      assert_true(tail.is_disabled())
      same(output.text_content().unwrap_or(""), "stat\nuptime")
      for
        (response, expected) in [
          (
            @js.from_entries([("json", @js.any("Denied"))]),
            if en {
              "Read access denied"
            } else {
              "设备拒绝读取"
            },
          ),
          (
            @js.from_entries([("json", @js.any("Missing"))]),
            if en {
              "Source not found"
            } else {
              "未找到该来源"
            },
          ),
          (@js.from_entries([("json", @js.any("Oversized"))]), "64 KiB"),
          (
            @js.from_entries([
              ("json", items([@js.any("Content"), @js.any("")])),
            ]),
            if en {
              "No entries"
            } else {
              "内容为空"
            },
          ),
          (
            @js.from_entries([("status", @js.any(503)), ("body", @js.any(""))]),
            if en {
              "Reading unavailable"
            } else {
              "暂时无法读取"
            },
          ),
        ] {
        result = response
        read_view.click()
        status.filter(has_text=expected).wait_for(timeout=3000)
        same(output.text_content().unwrap_or(""), "")
      }
      ignore(source.select_option("kernel-summary"))
      let summary = @js.from_entries([
        (
          "levels",
          items([
            @js.any(0),
            @js.any(0),
            @js.any(0),
            @js.any(3),
            @js.any(1),
            @js.any(0),
            @js.any(37),
            @js.any(0),
          ]),
        ),
        ("unknown", @js.any(1)),
        ("link_up", @js.any(5)),
        ("link_down", @js.any(2)),
        ("oom", @js.any(1)),
        ("io_errors", @js.any(0)),
      ])
      result = @js.from_entries([
        ("json", items([@js.any("Snapshot"), @js.any(summary)])),
      ])
      read_view.click()
      status.filter(has_text="256 KiB").wait_for()
      same(requests.last().unwrap(), "kernel-summary")
      assert_true(tail.is_disabled())
      assert_true(
        output
        .text_content()
        .unwrap_or("")
        .contains(if en { "Link up  5" } else { "链路接通  5" }),
      )
      assert_true(
        output
        .text_content()
        .unwrap_or("")
        .contains(if en { "Info  37" } else { "信息  37" }),
      )
      for width in [320, 390, 800, 1280] {
        for color_scheme in ["dark", "light"] {
          page.set_viewport_size(width~, height=844)
          page.emulate_media(color_scheme=theme_of(color_scheme))
          assert_true(
            @js.any(
              output.evaluate_full(
                Function(element_probe),
                arg=@pw.JsValue::from_string("fits"),
              ),
            ).cast(),
          )
        }
      }
      for
        (json, expected) in [
          (
            @js.any("Denied"),
            if en {
              "Read access denied"
            } else {
              "设备拒绝读取"
            },
          ),
          (@js.any("Empty"), if en { "No entries" } else { "内容为空" }),
          (
            items([@js.any("Content"), @js.any("private kernel text")]),
            if en {
              "Reading unavailable"
            } else {
              "暂时无法读取"
            },
          ),
          (
            items([
              @js.any("Snapshot"),
              @js.object_assign(
                @js.object_assign(@js.new_object(), summary),
                @js.from_entries([("levels", items([@js.any(3)]))]),
              ),
            ]),
            if en {
              "Reading unavailable"
            } else {
              "暂时无法读取"
            },
          ),
        ] {
        result = @js.from_entries([("json", @js.any(json))])
        read_view.click()
        status.filter(has_text=expected).wait_for()
        same(output.text_content().unwrap_or(""), "")
        assert_true(tail.is_disabled())
      }
    })
  }
}

///|
async test "switching matches a fresh dashboard in either language" {
  browser_slot.acquire()
  defer browser_slot.release()
  let browser = @pw.driver().chromium().launch(channel="chrome")
  defer @async.protect_from_cancel(() => browser.close())
  async fn read_view(page : @pw.Page) -> @js.Any {
    inspect_page(page, "fields")
  }
  let fixed_time = 1761768000000L
  let d = dashboard(browser, "en", fixed_time~)
  defer @async.protect_from_cancel(() => d.close())
  let page = d.page
  let other = dashboard(browser, "zh-CN", fixed_time~)
  defer @async.protect_from_cancel(() => other.close())
  let zh = other.page
  let initial = read_view(page)
  page.locator("#language").click()
  same(read_view(page), read_view(zh))
  page.locator("#language").click()
  same(read_view(page), initial)
  let file = page.locator("#bundle")
  file.set_input_files_full(
    Record(
      @pw.LocatorSetInputFilesArgFilesRecord::new(
        name="<draft>.olst",
        mime_type="application/octet-stream",
        buffer=b"test",
      ),
    ),
  )
  page.locator("#language").click()
  same(page.locator("#filename").text_content().unwrap_or(""), "<draft>.olst")
  same(
    @js.any(
      file.evaluate_full(
        Function(element_probe),
        arg=@pw.JsValue::from_string("fileName"),
      ),
    ),
    "<draft>.olst",
  )
  file.set_input_files_full(ListOfPath([]))
  same(
    page.locator("#filename").text_content().unwrap_or(""),
    "选择更新包",
  )
  page.locator("#language").click()
  same(page.locator("#filename").text_content().unwrap_or(""), "Choose update")
  d.interrupt()
  page.locator("#status[data-state=stale]").wait_for()
  let stale = page.locator("#feedback").text_content().unwrap_or("")
  page.context().set_offline(true)
  page.locator("#language").click()
  different(page.locator("#feedback").text_content().unwrap_or(""), stale)
  same(
    page.locator("#status").get_attribute("data-state").unwrap_or(""),
    "stale",
  )
  page.locator("#language").click()
  same(page.locator("#feedback").text_content().unwrap_or(""), stale)
}

///|
async test "language changes retain the editor, paused chart and running trial" {
  browser_slot.acquire()
  defer browser_slot.release()
  let browser = @pw.driver().chromium().launch(channel="chrome")
  defer @async.protect_from_cancel(() => browser.close())
  for lang in ["en", "zh-CN"] {
    let d = dashboard(browser, lang)
    defer @async.protect_from_cancel(() => d.close())
    let page = d.page
    let network = d.network
    page.locator("#resources summary").click()
    page.locator("#total[data-bytes]").wait_for()
    d.tick(101)
    page.locator("#traffic-plot[data-points='1']").wait_for()
    d.tick(102)
    page.locator("#traffic-plot[data-points='2']").wait_for()
    page.locator("#wired-toggle").click()
    page.locator("#traffic-plot").press("Home")
    let input = page.locator("#set-last")
    input.fill("10.42.0.138")
    ignore(
      @js.any(
        input.evaluate_full(
          Function(element_probe),
          arg=@pw.JsValue::from_string("rememberDraft"),
        ),
      ),
    )
    async fn snapshot() -> @js.Any {
      inspect_page(page, "draft")
    }
    let before = snapshot()
    same(before._get_by_index(1), true)
    let requests = []
    ignore(
      page.on_request(r => {
        requests.push(
          r.http_method() +
          " " +
          @js.new(@js.global_this()["URL"], [@js.any(r.url())])["pathname"].to_string(),
        )
      }),
    )
    async fn change() -> Unit {
      page.locator("#language").click()
    }
    change()
    same(snapshot(), before)
    same(
      page.locator("#traffic-pause").get_attribute("data-state").unwrap_or(""),
      "held",
    )
    same(
      page.locator("html").get_attribute("lang").unwrap_or(""),
      if lang == "en" {
        "zh-CN"
      } else {
        "en"
      },
    )
    same(vector(requests.filter(r => r != "GET /icons.svg")), items([]))
    network["deadline"] = @js.any(130)
    network["trial_id"] = @js.any("trial")
    d.push()
    let remaining = page.locator("#wired-remaining")
    remaining.filter(has_text="28").wait_for()
    let old = remaining.text_content().unwrap_or("")
    change()
    let updated = remaining.text_content().unwrap_or("")
    different(old, updated)
    matches(updated, "28")
    d.tick(103)
    remaining.filter(has_text="27").wait_for()
    d.tick(130)
    page.locator("#confirm:disabled").wait_for()
  }
}
