///|
type Node = @html.Node[String]

///|
fn group(class_name : String, items : Array[Node]) -> Node {
  Element(Div, [Class(class_name)], items)
}

///|
fn table(id : String, headings : Array[String]) -> Node {
  Element(Table, if id == "matrix" { [Class("vlans")] } else { [] }, [
    Element(Thead, [], [
      Element(Tr, [], headings.map(name => Element(Th, [], [Text(name)]))),
    ]),
    Element(Tbody, [Id(id)], []),
  ])
}

///|
fn page(chinese : Bool) -> Node {
  fn t(en : String, zh : String) -> String {
    if chinese {
      zh
    } else {
      en
    }
  }
  fn field(id : String, label : String) -> Node {
    Element(Label, [], [Text(label), Void(Input, [Required, Id(id)])])
  }
  fn check(id : String, label : String) -> Node {
    Element(Label, [Class("check")], [
      Void(Input, [Type("checkbox"), Id(id)]),
      Text(label),
    ])
  }
  fn action(id : String, label : String) -> Node {
    Element(
      Button,
      [
        Id(id),
        Type(
          if id == "reset" || id == "netreset" {
            "button"
          } else {
            "submit"
          },
        ),
      ],
      [Text(label)],
    )
  }
  fn status(id : String) -> Node {
    Element(P, [Id(id), Role("status")], [])
  }
  let editor : Node = Element(Form, [Id("editor"), Inert], [
    Element(H2, [], [
      Text(t("Port ", "端口 ")),
      Element(Span, [Id("port-number")], []),
    ]),
    Element(Label, [], [
      Text(t("Mode", "端口模式")),
      Element(Select, [Id("mode")], [
        Element(Option, [Value("a")], [Text("Access")]),
        Element(Option, [Value("t")], [Text("Trunk")]),
      ]),
    ]),
    Element(Label, [], [
      Text("PVID"),
      Void(Input, [Id("pvid"), Inputmode("numeric"), Maxlength("4")]),
    ]),
    Element(Label, [Id("tagfield")], [
      Text(t("Tagged VLANs", "带标签 VLAN")),
      Void(Input, [Id("tags"), Maxlength("64"), Placeholder("10, 20")]),
    ]),
    Element(P, [Id("hint")], [
      Text(
        t(
          "Use PVID 0 for tagged only. List up to 8 VLANs separated by commas.",
          "仅接收带标签帧时，PVID 设为 0。最多填写 8 个 VLAN，用英文逗号分隔。",
        ),
      ),
    ]),
    check("enabled", t("Enable port", "启用端口")),
    check(
      "isolated",
      t(
        "Isolate from other isolated ports", "与其他隔离端口互相隔离",
      ),
    ),
    action("save", t("Try changes", "试用更改")),
    action("reset", t("Reload", "重新载入")),
    status("note"),
  ])
  let network : Node = Element(Form, [Id("netform"), Inert], [
    check("enabledScope", t("Enable VLAN services", "启用 VLAN 服务")),
    check("manage", t("Allow Web management", "允许 Web 管理")),
    group("fields", [
      field("lanip", t("Static IPv4 /24", "静态 IPv4 /24")),
      field("lanvid", "VLAN ID"),
    ]),
    check(
      "autoip",
      t("Obtain IPv4 via DHCP on P1", "通过 P1 自动获取 IPv4"),
    ),
    check("dhcp", t("DHCP server", "DHCP 服务")),
    group("fields", [
      field("first", t("Pool start", "起始地址")),
      field("last", t("Pool end", "结束地址")),
      field("ttl", t("Lease (seconds)", "租期（秒）")),
      field("hostname", t("Host under .test", "主机名（.test）")),
    ]),
    check("dns", t("Local DNS", "本地 DNS")),
    Element(P, [], [
      Text(
        t(
          "Use a distinct private /24 or 192.0.2.0/24, up to 100 leases and a lowercase label of 1–10 characters. Set port membership separately.",
          "使用独立的私有 /24 网段或 192.0.2.0/24，地址池最多 100 个地址，主机名用 1–10 个小写字母、数字或连字符。请另行设置端口成员。",
        ),
      ),
    ]),
    action("netapply", t("Try network settings", "试用网络配置")),
    action("netreset", t("Reload", "重新载入")),
  ])
  let ids = Array::makei(5, i => (i + 1).to_string())
  let ports : Array[Node] = ids.map(p => {
    Element(Button, [Type("button"), Disabled, DataPort(p), Id("socket" + p)], [
      Element(Span, [Class("jack")], [Element(I, [], [])]),
      Element(B, [], [Text("P" + p)]),
      Element(Small, [], []),
    ])
  })
  let port = t("Port", "端口")
  fn heading(en : String, zh : String) -> Node {
    Element(H2, [], [Text(t(en, zh))])
  }
  let panels : Node = Element(Section, [], [
    group("panel", [
      group("face", [
        Element(B, [], [Text("SW–05")]),
        Element(Span, [], [Text("QEMU   /   ARM64")]),
      ]),
      group("ports", ports),
    ]),
    Element(Article, [], [
      heading("Port counters", "端口统计"),
      group("scroll", [
        table("traffic", [
          port,
          t("RX frames", "接收帧"),
          t("TX frames", "发送帧"),
          t("RX bytes", "接收字节"),
          t("TX bytes", "发送字节"),
          t("Drops", "丢弃"),
        ]),
      ]),
      Element(P, [], [
        Text(
          t(
            "TX counts requested copies. Drops include filtered frames.", "发送统计按请求转发的副本计算，丢弃包含被过滤的帧。",
          ),
        ),
      ]),
    ]),
    Element(Article, [], [
      heading("VLAN membership", "VLAN 成员"),
      table("matrix", ["VLAN", ..ids.map(p => "P" + p)]),
      Element(P, [], [
        Text(
          t(
            "U · Untagged (PVID)　 T · Tagged", "U · 无标签（PVID）　 T · 带标签",
          ),
        ),
      ]),
    ]),
    Element(Article, [], [
      heading("Learned addresses", "MAC 地址表"),
      table("fdb", ["MAC", "VLAN", port]),
    ]),
    Element(Article, [Id("network")], [
      heading("Management and services", "管理与服务"),
      Element(Label, [], [
        Text(t("VLAN profile", "VLAN 配置")),
        Element(
          Select,
          [Id("scope"), Disabled],
          Array::makei(4, i => {
            Element(
              Option,
              [Id("scope-" + i.to_string()), Value(i.to_string())],
              [],
            )
          }),
        ),
      ]),
      Element(P, [Id("address")], []),
      network,
      status("netnote"),
    ]),
    Element(Article, [], [
      heading("DHCP leases", "DHCP 租约"),
      group("scroll", [
        table("leases", ["IPv4", "MAC", t("Remaining", "剩余时间")]),
      ]),
    ]),
  ])
  let aside : Node = Element(Aside, [], [
    Element(Div, [Id("trial")], [
      Element(Strong, [Id("remaining")], []),
      Element(P, [Id("warning")], []),
      action("confirm", t("Confirm and save", "确认并保存")),
      action("cancel", t("Revert", "立即回滚")),
    ]),
    status("storage"),
    editor,
    Element(P, [], [
      Text(
        t(
          "Only confirmed settings survive a restart. Lights show administrative state.",
          "重启后只保留已确认的配置。端口灯表示管理启用状态。",
        ),
      ),
    ]),
  ])
  Element(Template, [Id(t("en", "zh"))], [
    Element(Header, [], [
      Element(Div, [], [
        Void(Img, [Src("/symbol.svg"), Alt("")]),
        Text("OpenLepus"),
      ]),
      Element(Nav, [], [
        Element(Span, [Id("health"), Role("status")], [
          Text(t("Connecting…", "连接中…")),
        ]),
        Element(A, [Href("?lang=" + t("zh", "en"))], [
          Text(t("简体中文", "English")),
        ]),
      ]),
    ]),
    Element(Main, [], [
      group("title", [
        Element(H1, [], [Text(t("Switch", "交换机"))]),
        Element(Span, [Id("active")], []),
      ]),
      group("grid", [panels, aside]),
    ]),
  ])
}

///|
async fn main {
  guard @env.args() is [_, target, ..] else { fail("Expected output path") }
  fn row(id : String, cells : Array[Node]) -> Node {
    Element(Template, [Id(id + "-row")], [Element(Tr, [], cells)])
  }
  let path = if @env.args().length() == 3 {
    @env.args()[2]
  } else {
    @artifacts.path(
      "wasm-gc/release/build/openlepus/dashboard/switch/switch.wasm",
    )
  }
  let title = "OpenLepus · SW–05"
  let output = @html.document(
    head=[
      Void(Meta, [
        Name("viewport"),
        Content("width=device-width,initial-scale=1"),
      ]),
      Void(Meta, [Name("ui-wasm-main"), Content("/switch.wasm")]),
      Void(Meta, [Name("color-scheme"), Content("light dark")]),
      Void(Link, [Rel("icon"), Href("/symbol.svg")]),
      Element(Title, [], [Text(title)]),
    ],
    body=[
      Element(Div, [Id("app")], [Text(title)]),
      page(false),
      page(true),
      row("empty", [Element(Td, [Colspan("3")], [])]),
      row(
        "wide",
        [Element(Th, [], []), ..Array::make(5, Node::Element(Td, [], []))],
      ),
      row(
        "matrix",
        [
          Element(Th, [], []),
          ..Array::make(5, Node::Element(Td, [], [Element(Span, [], [])])),
        ],
      ),
      row("short", Array::make(3, Element(Td, [], []))),
    ],
    css=stylesheet(),
    script=@scripts.adapter(@fs.read_binary(path), shared=""),
  )
  @fs.write_text(target, output)
}

///|
fn stylesheet() -> String raise {
  let colors = [
    ("page", @design.c_page),
    ("paper", @design.c_surface),
    ("ink", @design.c_text),
    ("sub", @design.c_sub),
    ("line", @design.c_border),
    ("blue", @design.c_accent),
    ("teal", @design.c_positive),
    ("soft", @design.c_soft),
  ]
  @css.compile([], optimize=true, colors~, data_theme=false, sheet=[
    Global(@css.universal(), [BoxSizing(BorderBox)]),
    Global(@css.tag(Body), [
      Margin([Px(0)]),
      Color(Var(@design.c_text)),
      Background([Var(@design.c_page)]),
      Font([Px(15), LineHeight(Number(1.45)), Family([SystemUi, SansSerif])]),
      FontVariantNumeric(TabularNums),
    ]),
    Group([@css.tag(Main), @css.tag(Header)], [
      PaddingInline([Max([Px(24), (Vw(100) - Px(1120)) / Number(2)])]),
    ]),
    Global(@css.tag(Main), [PaddingBottom(Px(50))]),
    Group(
      [
        @css.tag(Header),
        @css.tag(Header).descendant(@css.tag(Div)),
        @css.tag(Nav),
        @css.class_name("title"),
        @css.class_name("face"),
        @css.class_name("check"),
        @css.id("health"),
      ],
      [Display(Flex), AlignItems(Center), Gap([Px(10)])],
    ),
    Group(
      [@css.tag(Header), @css.class_name("title"), @css.class_name("face")],
      [JustifyContent(SpaceBetween)],
    ),
    Global(@css.tag(Header), [
      Height(Px(68)),
      Background([Var(@design.c_surface)]),
      BorderBottom([Px(1), Solid, Var(@design.c_border)]),
    ]),
    Global(@css.tag(Header).descendant(@css.tag(Div)), [
      FontSize(Px(21)),
      FontWeight(730),
      LetterSpacing(Calc(Px(-7) / Number(10))),
    ]),
    Global(@css.tag(Img), [Width(Px(32))]),
    Global(@css.tag(Nav), [Gap([Px(22)]), FontSize(Px(14))]),
    Global(@css.tag(A), [
      Color(Var(@design.c_accent)),
      TextDecoration(None),
      Padding([Px(12), Px(0)]),
    ]),
    Global(@css.id("health"), [Gap([Px(7)]), Color(Var(@design.c_sub))]),
    Global(@css.id("health").attr("data-live").before(), [Content(Text(""))]),
    Group(
      [
        @css.id("health").attr("data-live").before(),
        @css.class_name("jack").descendant(@css.tag(I)),
      ],
      [
        Background([Hex(0x2abe97)]),
        Width(Px(8)),
        Height(Px(8)),
        BorderRadius([Percent(50)]),
      ],
    ),
    Global(@css.class_name("title"), [Margin([Px(28), Px(0), Px(20)])]),
    Global(@css.class_name("title").descendant(@css.tag(Span)), [
      Font([Px(14), Family([UiMonospace, Monospace])]),
      Color(Var(@design.c_sub)),
    ]),
    Group([@css.tag(H1), @css.tag(H2)], [
      Margin([Px(0)]),
      FontWeight(670),
      LetterSpacing(Em(-0.04)),
    ]),
    Global(@css.tag(H1), [FontSize(Px(32))]),
    Global(@css.tag(H2), [FontSize(Px(19)), MarginBottom(Px(15))]),
    Global(@css.class_name("grid"), [
      Display(Grid),
      GridTemplateColumns([MinMax(Zero, Fr(1)), Px(330)]),
      Gap([Px(22)]),
      AlignItems(Start),
    ]),
    Group([@css.tag(Section), @css.tag(Aside)], [MinWidth(Px(0))]),
    Group([@css.tag(Article), @css.tag(Aside), @css.class_name("panel")], [
      Border([Px(1), Solid, Var(@design.c_border)]),
      BorderRadius([Px(16)]),
      Background([Var(@design.c_surface)]),
      Padding([Px(22)]),
    ]),
    Global(@css.tag(Article), [MarginTop(Px(18))]),
    Global(@css.tag(Aside), [Position(Sticky), Top(Px(16))]),
    Global(@css.class_name("panel"), [
      Background([
        LinearGradient(Angle(Deg(115)), [
          Color(Hex(0x243353)),
          Color(Hex(0x121c31)),
        ]),
      ]),
      Color(Hex(0xffffff)),
      Border([Zero]),
    ]),
    Global(@css.class_name("face"), [
      Font([Px(13), Family([UiMonospace, Monospace])]),
      LetterSpacing(Calc(Px(15) / Number(10))),
      MarginBottom(Px(14)),
    ]),
    Global(@css.class_name("face").descendant(@css.tag(Span)), [
      FontSize(Px(12)),
      Color(Hex(0xbac8df)),
    ]),
    Global(@css.class_name("ports"), [
      Display(Grid),
      GridTemplateColumns([Repeat(5, [Fr(1)])]),
      Gap([Px(8)]),
    ]),
    Group([@css.tag(Button), @css.tag(Input), @css.tag(Select)], [
      Font([Inherit]),
      Inherit(Color),
      Border([Px(1), Solid, Var(@design.c_border)]),
      BorderRadius([Px(9)]),
      Background([Var(@design.c_surface)]),
      MinHeight(Px(44)),
      Padding([Px(9), Px(12)]),
    ]),
    Group([@css.tag(Button), @css.tag(Select), @css.class_name("check")], [
      Cursor(Pointer),
    ]),
    Global(@css.tag(Button).hover(), [BorderColor([Var(@design.c_accent)])]),
    Global(@css.tag(Button).disabled(), [Opacity(Number(0.6)), Cursor(Default)]),
    Global(@css.class_name("ports").descendant(@css.tag(Button)), [
      MinWidth(Px(0)),
      Padding([Px(12), Px(0), Px(9)]),
      Background([Hex8(0xffffff08)]),
      BorderColor([Hex8(0xffffff25)]),
      Display(Grid),
      JustifyItems(Center),
      Gap([Px(3)]),
    ]),
    Group(
      [
        @css.class_name("ports").descendant(@css.tag(Button).hover()),
        @css.class_name("ports").descendant(
          @css.attr_eq("aria-pressed", "true"),
        ),
      ],
      [Background([Hex8(0x5365ff38)]), BorderColor([Hex(0xa9b4ff)])],
    ),
    Global(@css.class_name("ports").descendant(@css.tag(Small)), [
      Color(Hex(0xced9ed)),
      FontSize(Px(12)),
    ]),
    Global(@css.class_name("jack"), [
      Display(Block),
      Position(Relative),
      Width(Min([Px(64), Percent(72)])),
      AspectRatio(Number(1.48)),
      Background([Hex(0x080e1e)]),
      Border([Px(3), Solid, Hex(0x8d9ab2)]),
      BorderRadius([Px(4)]),
      Margin([Px(5), Px(0), Px(7)]),
      BoxShadow([Inset(Zero, Zero, Zero, Px(2), Hex(0x26334b))]),
    ]),
    Group([@css.class_name("jack").before(), @css.class_name("jack").after()], [
      Position(Absolute),
      Content(Text("")),
      Left(Percent(20)),
      Right(Percent(20)),
      Height(Percent(29)),
      Top(Percent(8)),
      Background([
        RepeatingLinearGradient(Angle(Deg(90)), [
          Range(Hex(0xd9ae68), Zero, Percent(6)),
          Range(Transparent, Percent(6), Percent(13)),
        ]),
      ]),
    ]),
    Global(@css.class_name("jack").after(), [
      Left(Percent(30)),
      Right(Percent(30)),
      Top(Auto),
      Bottom(Px(-2)),
      Background([Hex(0x162238)]),
      BorderRadius([Px(3)]),
    ]),
    Global(@css.class_name("jack").descendant(@css.tag(I)), [
      Position(Absolute),
      Bottom(Percent(7)),
      Left(Percent(5)),
      Background([Hex(0x6b7489)]),
      Width(Percent(12)),
      Height(Percent(14)),
      BorderRadius([Px(1)]),
    ]),
    Global(@css.class_name("up").descendant(@css.tag(I)), [
      Background([Hex(0x52efbe)]),
      BoxShadow([Shadow(Zero, Zero, Px(6), Zero, Hex8(0x52efbe80))]),
    ]),
    Global(@css.class_name("scroll"), [Overflow([Auto])]),
    Global(@css.tag(Table), [
      Width(Percent(100)),
      BorderCollapse(Collapse),
      FontSize(Px(14)),
      TextAlign(Right),
    ]),
    Group([@css.tag(Th), @css.tag(Td)], [
      Padding([Px(10), Px(7)]),
      WhiteSpace(Nowrap),
      BorderBottom([Px(1), Solid, Var(@design.c_border)]),
    ]),
    Global(@css.tag(Thead), [FontSize(Px(13)), Color(Var(@design.c_sub))]),
    Global(@css.tag(Th), [FontWeight(570)]),
    Group([@css.tag(Td).first_child(), @css.tag(Th).first_child()], [
      TextAlign(Left),
      PaddingLeft(Px(0)),
    ]),
    Group([@css.tag(Td).last_child(), @css.tag(Th).last_child()], [
      PaddingRight(Px(0)),
    ]),
    Global(
      @css.tag(Tbody)
      .descendant(@css.tag(Tr).last_child())
      .child(@css.universal()),
      [Border([Zero])],
    ),
    Group(
      [
        @css.class_name("vlans").descendant(@css.attr_eq("data-mode", "U")),
        @css.class_name("vlans").descendant(@css.attr_eq("data-mode", "T")),
      ],
      [
        Display(InlineBlock),
        FontWeight(700),
        TextAlign(Center),
        Width(Px(27)),
        BorderRadius([Px(5)]),
        Background([Var(@design.c_soft)]),
        Color(Var(@design.c_accent)),
      ],
    ),
    Global(
      @css.class_name("vlans").descendant(@css.attr_eq("data-mode", "T")),
      [Background([Hex8(0x28c59520)]), Color(Var(@design.c_positive))],
    ),
    Global(@css.tag(P), [
      Color(Var(@design.c_sub)),
      FontSize(Px(13)),
      Margin([Px(12), Px(0), Px(0)]),
    ]),
    Global(@css.tag(Label), [
      Display(Block),
      FontSize(Px(14)),
      MarginTop(Px(13)),
      FontWeight(550),
    ]),
    Group(
      [
        @css.tag(Select),
        @css.tag(Input).not([@css.attr_eq("type", "checkbox")]),
      ],
      [
        Display(Block),
        Width(Percent(100)),
        FontWeight(400),
        FontSize(Px(16)),
        MarginTop(Px(6)),
      ],
    ),
    Global(@css.class_name("check"), [MinHeight(Px(44)), Margin([Px(3), Px(0)])]),
    Global(@css.tag(Input).attr_eq("type", "checkbox"), [
      AccentColor(Hex(0x3432e8)),
      MinHeight(Px(0)),
      Width(Px(18)),
      Height(Px(18)),
      Margin([Px(0)]),
    ]),
    Group([@css.id("save"), @css.id("netapply")], [
      Background([Hex(0x3432e8)]),
      Color(Hex(0xffffff)),
      Border([Zero]),
      FontWeight(600),
      Margin([Px(10), Px(8), Px(0), Px(0)]),
    ]),
    Global(@css.id("note"), [Color(Var(@design.c_accent)), FontSize(Px(14))]),
    Global(@css.id("note").empty(), [Display(None)]),
    Global(
      @css.id("editor")
      .has([@css.tag(Option).attr_eq("value", "a").checked()])
      .descendant(@css.is_any([@css.id("tagfield"), @css.id("hint")])),
      [Display(None)],
    ),
    Media(MaxWidth(Px(800)), [
      Group([@css.tag(Main), @css.tag(Header)], [PaddingInline([Px(12)])]),
      Global(@css.tag(Header), [Height(Px(56))]),
      Global(@css.tag(Header).descendant(@css.tag(Div)), [
        FontSize(Px(16)),
        Gap([Px(4)]),
      ]),
      Global(@css.tag(Img), [Width(Px(24))]),
      Global(@css.tag(Nav), [Gap([Px(10)]), FontSize(Px(12))]),
      Global(@css.class_name("title"), [Margin([Px(16), Px(0)])]),
      Global(@css.class_name("title").descendant(@css.tag(Span)), [
        FontSize(Px(12)),
      ]),
      Global(@css.tag(H1), [FontSize(Px(24))]),
      Global(@css.class_name("grid"), [
        Display(Flex),
        FlexDirection(Column),
        Gap([Px(12)]),
      ]),
      Global(@css.tag(Section), [Display(Contents)]),
      Group([@css.tag(Article), @css.tag(Aside), @css.class_name("panel")], [
        Width(Percent(100)),
        Padding([Px(14)]),
        Margin([Px(0)]),
      ]),
      Global(@css.tag(Aside), [Order(Integer(1)), Position(Static)]),
      Global(@css.tag(Article), [Order(Integer(2))]),
      Global(@css.class_name("panel"), [Padding([Px(12), Px(8)])]),
      Global(@css.class_name("ports"), [Gap([Px(4)])]),
      Global(@css.class_name("ports").descendant(@css.tag(Small)), [
        FontSize(Px(12)),
      ]),
      Global(@css.class_name("face"), [PaddingInline([Px(4)])]),
      Group([@css.tag(Th), @css.tag(Td)], [Padding([Px(9), Px(4)])]),
      Global(@css.tag(Table), [FontSize(Px(13))]),
    ]),
    Global(@css.id("trial"), [
      Background([Var(@design.c_soft)]),
      BorderRadius([Px(10)]),
      Padding([Px(14)]),
      MarginBottom(Px(14)),
    ]),
    Group(
      [
        @css.id("trial").not([@css.class_name("active")]),
        @css.id("storage").empty(),
      ],
      [Display(None)],
    ),
    Global(@css.id("storage"), [
      Margin([Px(0), Px(0), Px(12)]),
      Color(Var(@design.c_positive)),
    ]),
    Global(@css.id("confirm"), [
      Background([Hex(0x3432e8)]),
      Color(Hex(0xffffff)),
      Border([Zero]),
      Margin([Px(12), Px(6), Px(0), Px(0)]),
      FontWeight(600),
    ]),
    Global(@css.class_name("fields"), [
      Display(Grid),
      GridTemplateColumns([
        AutoFit([MinMax(Min([Px(190), Percent(100)]), Fr(1))]),
      ]),
      ColumnGap(Px(14)),
    ]),
    Global(@css.id("netnote"), [Color(Var(@design.c_accent))]),
    Global(@css.id("netform").descendant(@css.attr("hidden")), [Display(None)]),
    Global(@css.id("netform").descendant(@css.tag(Input).disabled()), [
      Opacity(Number(0.55)),
    ]),
  ])
}
