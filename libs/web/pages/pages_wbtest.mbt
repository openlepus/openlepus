///|
test "capabilities select semantic cards before styling or translation" {
  for profile in [Profile::Host, Guest, Router, Tf, System] {
    let cards = profile.compose(@ui.card_library())
    assert_true(cards is [.., Device, Memory, Trend])
    match profile {
      Host | Guest => assert_eq(cards.length(), 3)
      Router | Tf | System => {
        assert_true(
          cards
          is [
            Throughput,
            Interface(Wan),
            Interface(Lan),
            Diagnostics,
            Dns,
            Clients,
            Radio,
            Settings(Wireless),
            Settings(Wired),
            ..,
          ],
        )
        if profile is (Tf | System) {
          assert_true(cards is [.., Settings(System), Device, Memory, Trend])
          assert_eq(cards.length(), 13)
        } else {
          assert_eq(cards.length(), 12)
        }
      }
    }
  }
}

///|
test "task pages assemble reusable components without implicit siblings" {
  let access : Array[@ui.Card] = [Settings(Wireless), Clients]
  let care : Array[@ui.Card] = [Device, Settings(System), Memory, Trend]
  assert_eq(Profile::Router.compose(access), access)
  assert_eq(Profile::Host.compose(access), [])
  assert_eq(Profile::System.compose(care), care)
  assert_eq(Profile::Router.compose(care), [Device, Memory, Trend])
  assert_eq(Profile::System.compose([..access, Clients]), access)
  for lang in [@ui.ZhCN, @ui.En] {
    for card in @ui.card_library() {
      let html = Profile::System.html(lang~, cards=[card])
      assert_eq(
        html.contains(" id=\"controller\""),
        card.topics().contains(Network),
      )
      for other in @ui.card_library() {
        let id = other.anchor().id()
        assert_eq(html.contains(" id=\"" + id + "\""), other == card)
      }
    }
  }
}

///|
test "diagnostics work by themselves and restart requires an installed system" {
  for lang in [@ui.ZhCN, @ui.En] {
    let diagnostics = Profile::System.html(lang~, cards=[Diagnostics])
    for check in @ui.diagnostics() {
      assert_true(
        diagnostics.contains(@ui.Element::DiagnosticResult(check).id()),
      )
      assert_true(diagnostics.contains(@ui.Element::DiagnosticAge(check).id()))
    }
    assert_false(diagnostics.contains("id=\"open-system\""))
    for
      id in [
        @ui.Element::ServiceRestartRefresh,
        ServiceRestartManager,
        ServiceRestartNetwork,
        ServiceRestartHttps,
        ServiceRestartNtp,
        ServiceRestartDns,
        ServiceRestartDhcp,
        ServiceRestartReview,
        ServiceRestartConfirm,
        ServiceRestartCancel,
        ServiceRestartFeedback,
      ] {
      assert_true(diagnostics.contains("id=\"\{id.id()}\""))
      assert_true(Profile::Router.html(lang~).contains("id=\"\{id.id()}\""))
    }
    assert_true(diagnostics.contains(lang.text(ServiceRestartDns)))
    assert_true(diagnostics.contains(lang.text(ServiceRestartDhcp)))
    let system = Profile::System.html(lang~)
    assert_true(system.contains("id=\"open-system\""))
    assert_true(system.contains(lang.text(RescueGuide)))
    for id in ["show-restart", "do-restart", "cancel-restart", "restart-result"] {
      assert_true(system.contains("id=\"\{id}\""))
      assert_false(Profile::Router.html(lang~).contains("id=\"\{id}\""))
    }
  }
}

///|
test "a read-only radio summary has no settings or maintenance dependency" {
  assert_eq(@ui.page_topics([Radio]), [Network, Uptime])
  for lang in [@ui.ZhCN, @ui.En] {
    let summary = Profile::Router.html(lang~, cards=[Radio])
    let editor = Profile::Router.html(lang~, cards=[Settings(Wireless)])
    for id in [@ui.Element::WifiState, WifiName, WifiWhen, WifiClients] {
      let attr = " id=\"" + id.id() + "\""
      assert_true(summary.contains(attr))
      assert_false(editor.contains(attr))
    }
    for id in [@ui.Element::Toggle(Wireless), WifiSsid, WifiPassword, WifiApply] {
      let attr = " id=\"" + id.id() + "\""
      assert_false(summary.contains(attr))
      assert_true(editor.contains(attr))
    }
  }
}

///|
test "the dashboard generates the correct scope, ranges and both palettes" {
  assert_true(Profile::Host.html().contains("本机只读"))
  let guest = Profile::Guest.html()
  assert_true(guest.contains("Overview · OpenLepus Router"))
  assert_true(guest.contains("class=\"brand-product\">Router</span>"))
  assert_true(guest.contains("OpenLepus OS"))
  assert_true(guest.contains("客体只读"))
  assert_false(guest.contains("本机只读"))
  for seconds in [60, 300, 900] {
    assert_true(guest.contains("data-range=\"\{seconds}\""))
  }
  let css = dashboard_css()
  assert_true(css.contains("--accent:#3543e9;"))
  assert_true(css.contains("--accent:#95adff;"))
}

///|
test "data, accessibility attributes and text escape markup exactly once" {
  let input = "<雪&\"'>"
  let node = el(Span, attrs=[AriaLabel(input), DataState(input)], [Text(input)])
  let out = StringBuilder()
  node.write(out, identify=@ui.Element::id)
  let escaped = "&lt;雪&amp;&quot;&#39;&gt;"
  assert_eq(
    out.to_string(),
    "<span aria-label=\"\{escaped}\" data-state=\"\{escaped}\">\{escaped}</span>",
  )
}

///|
test "void tags, boolean attributes and SVG preserve their semantics" {
  let page = Profile::Host.html()
  assert_false(page.contains("</img>"))
  assert_true(page.contains(" disabled>"))
  assert_true(page.contains("viewBox=\"0 0 1000 200\""))
  assert_true(page.contains("aria-pressed=\"false\""))
  assert_true(page.contains("data-range=\"60\" aria-pressed=\"true\""))
}

///|
test "static CSS retains breakpoints, lengths, and theme references" {
  let css = dashboard_css()
  assert_true(
    css.replace_all(old=" ", new="").contains("@media(max-width:800px)"),
  )
  assert_true(css.contains("color:var(--accent)"))
  assert_true(css.contains("gap:8px"))
  assert_true(css.contains("display:flex"))
}

///|
test "both languages bind unique elements and expose only the profile's capabilities" {
  let files : Map[String, Bool] = Map([])
  for profile in [Profile::Host, Guest, Router, Tf, System] {
    for lang in [@ui.ZhCN, @ui.En] {
      let filename = profile.filename(lang)
      assert_false(files.contains(filename))
      files[filename] = true
      let page = profile.html(lang~)
      assert_true(page.contains("data-l-0="))
      assert_true(page.contains("lang=\"\{lang.tag()}\""))
      let ids : Map[String, Bool] = Map([])
      for part in page.split(" id=\"").drop(1) {
        guard part.split_once("\"") is Some((key, _)) else {
          fail("invalid id")
        }
        let id = key.to_owned()
        assert_false(ids.contains(id))
        ids[id] = true
      }
      for attr in ["aria-controls", "aria-labelledby"] {
        for part in page.split(" \{attr}=\"").drop(1) {
          guard part.split_once("\"") is Some((key, _)) else {
            fail("invalid reference")
          }
          // Each ARIA ID reference must resolve, including names composed
          // from both a disclosure action and its section heading.
          assert_false(key.is_empty())
          for id in key.split(" ") {
            if !ids.contains(id.to_owned()) {
              fail("\{attr} refers to missing id \{id} in \{filename}")
            }
          }
        }
      }
      let router = profile is (Router | Tf | System)
      assert_eq(page.contains("data-bind=\"disk_sample\""), profile is System)
      for action in @ui.probe_actions {
        let code = @ui.Message::Probe(action).code()
        assert_eq(page.contains("data-bind=\"\{code}\""), router)
      }
      assert_eq(
        page.contains(
          "id=\"dhcp-status\" data-state=\"absent\"><span></span><span></span><span></span><span></span>",
        ),
        router,
      )
      assert_eq(page.contains(">\{lang.text(AddReservation)}</button>"), router)
      for field in @ui.address_fields() {
        assert_eq(ids.contains(@ui.Element::Address(field).id()), router)
      }
      for
        id in [
          @ui.Element::Panel(Wireless),
          Setup,
          SetupEdit,
          SetupAddress,
          SetupGuide,
          SetupRoute,
          SetupNext,
          SetupFallback,
          SetupReconnect,
          SetDhcp,
          DhcpStatus,
          Reservations,
          ReservationHint,
          ReservationList,
          WanSource,
          WanResolver,
          Dns,
          DnsLocal(Wired),
          DnsUpstream(Wireless),
          DnsCount(Wired, Queries),
          WifiPassword,
          ServiceHealth,
          Controller,
        ] {
        assert_eq(ids.contains(id.id()), router)
      }
      for id in [@ui.Element::Panel(System), DoRestart, DoReset] {
        assert_eq(ids.contains(id.id()), profile is (System | Tf))
      }
      for id in [@ui.Element::Firmware(Bundle), Firmware(Install), Accept] {
        assert_eq(ids.contains(id.id()), profile is System)
      }
      for seconds in @ui.trend_windows_seconds() {
        assert_eq(ids.contains(@ui.Element::Range(seconds).id()), !router)
      }
      for i in 0..<@ui.PLOT_TICKS {
        assert_eq(ids.contains(@ui.Element::Tick(i).id()), !router)
        assert_eq(ids.contains(@ui.Element::At(i).id()), !router)
      }
    }
  }
}

///|
test "Rescue subscribes in both profiles and only offers operations for known media" {
  for lang in [@ui.ZhCN, En] {
    for media in @rescue.Media::all() {
      for writable in [false, true] {
        let html = rescue_page(lang, media, writable~)
        assert_true(html.contains("prefers-color-scheme:dark"))
        assert_true(html.contains("color-scheme:light"))
        assert_true(html.contains("color-scheme:dark"))
        assert_false(html.contains("data-l-"))
        assert_true(html.contains("data-state=\"uefi\""))
        assert_true(html.contains("data-state=\"snp\""))
        let standalone = rescue_page(
          lang,
          media,
          writable~,
          platform=StandaloneUBoot,
        )
        assert_true(standalone.contains("data-state=\"uboot\""))
        assert_true(standalone.contains("data-state=\"ethernet\""))
        assert_true(standalone.contains("data-state=\"unavailable\""))
        assert_false(standalone.contains("<button"))
        assert_false(standalone.contains("<form"))
        assert_false(standalone.contains("/recovery.js"))
        let has = (element : @ui.FirmwareElement) => {
          html.contains("id=\"\{element.id()}\"")
        }
        assert_true(html.contains("src=\"/app.js\""))
        assert_true(has(Activity) && has(MediaNote))
        assert_eq(has(Check), media == Unverified)
        let template = writable && media == Unverified
        let install = template || (writable && media.action() is Some(Install))
        let repair = writable && media.action() is Some(Repair)
        assert_eq(has(InstallTemplate), template)
        assert_eq(has(Provision), install)
        assert_eq(has(Repair), repair)
        assert_eq(has(Approve), install || repair)
        assert_false(html.contains("type=\"password\""))
        assert_eq(has(Install), install || repair)
        if install || repair {
          assert_true(
            html.contains(
              "id=\"\{@ui.FirmwareElement::Install.id()}\" type=\"button\" disabled",
            ),
          )
        }
      }
    }
  }
}

///|
test "alternate text stays inside its display attribute" {
  let out = StringBuilder()
  let page = el(Span, [Text("Hello")])
  page.write(
    out,
    identify=@ui.Element::id,
    alternate=Some(el(Span, [Text("\"<&>")])),
  )
  assert_eq(
    out.to_string(),
    "<span data-l-0=\"&quot;&lt;&amp;&gt;\">Hello</span>",
  )
}

///|
fn Profile::html(
  self : Profile,
  lang~ : @ui.Locale = ZhCN,
  cards? : Array[@ui.Card],
) -> String {
  let styles : StyleRegistry = { entries: [], }
  let other : @ui.Locale = if lang == En { ZhCN } else { En }
  self
  .view(lang~, cards?)
  .lower(styles)
  .to_html(
    self.view(lang=other, cards?).lower(styles),
    identify=@ui.Element::id,
  )
}

///|
fn dashboard_css() -> String {
  dashboard_assets().1
}

///|
test "Luna classes are shared across locales and coexist with semantic hooks" {
  let (pages, css) = dashboard_assets()
  assert_eq(pages.length(), 10)
  let classes = @css.attrs([@design.split_row]).class_name
  for item in pages {
    assert_true(item.2.contains(classes))
    assert_false(item.2.contains(" style="))
    assert_false(item.2.contains("<style"))
  }
  for name in classes.split(" ") {
    assert_eq(css.split("." + name.to_owned() + "{").count(), 2)
  }
  let styles : StyleRegistry = { entries: [], }
  let tree = el(Span, attrs=[Class("hint"), Inline(@design.split_row)], []).lower(
    styles,
  )
  assert_true(
    tree.to_html(tree, identify=@ui.Element::id).contains("hint " + classes),
  )
  assert_eq(styles.compile(), @css.stylesheet([@design.split_row]))
}

///|
test "all dashboard variants load one application module" {
  for (_, _, html) in dashboard_assets().0 {
    assert_true(html.contains("/app.js"))
    assert_false(html.contains(".wasm"))
  }
}

///|
test "plug compositions include only supported interfaces and service panels" {
  for mode in [Station, Setup, Lab, Dual] {
    let (html, sheet) = plug_assets(mode~)
    fn has(id : String) {
      html.contains(" id=\"\{id}\"")
    }
    assert_true(html.contains("Smart plug · OpenLepus Router"))
    assert_true(html.contains("智能插座"))
    for id in ["ssid", "signal", "channel", "auth", "resolver"] {
      assert_eq(has(id), mode is (Station | Dual))
    }
    for id in ["hotspot", "nat-used", "nat-tcp", "nat-udp", "nat-evicted"] {
      assert_eq(has(id), mode is Dual)
    }
    assert_eq(has("lan-ip"), mode is (Setup | Lab | Dual))
    assert_eq(has("wan-ip"), mode is (Station | Lab | Dual))
    assert_eq(has("ap-ip"), mode is Dual)
    for id in ["client", "client-details", "server", "lease-time", "lease-left"] {
      assert_eq(has(id), mode is (Station | Lab | Dual))
    }
    for
      id in [
        "pool", "leases", "lease-details", "lease-row", "lease-count", "pool-time",
        "record", "answers",
      ] {
      assert_eq(has(id), mode is (Setup | Lab | Dual))
    }
    for
      id in [
        "mdns", "processor", "power-panel", "bar", "traffic-plot", "management",
        "download-volume", "upload-volume",
      ] {
      assert_true(has(id))
    }
    assert_false(has("hostname"))
    assert_true(sheet.contains("#toggle"))
  }
  let (pages, sheet) = dashboard_assets()
  assert_false(sheet.contains("#toggle"))
  for item in pages {
    let (_, _, html) = item
    assert_false(html.contains("power-panel"))
  }
}
