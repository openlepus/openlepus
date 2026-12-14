///|
priv struct Dashboard {
  lang : @model.Locale
  scope : String
  periods : Array[Int32]
  selected : Int32
}

///|
fn icon(name : String, theme~ : Bool = false) -> Html {
  let attrs : Array[Attr] = [Href("/icons.svg#" + name)]
  if theme {
    attrs.push(Id("theme-icon"))
  }
  el(Svg, attrs=[Class("icon"), AriaHidden(true)], [el(Use, attrs~, [])])
}

///|
fn icon_button(
  symbol : String,
  label : String,
  attrs : Array[Attr],
  class_name~ : String = "icon-btn",
  theme~ : Bool = false,
) -> Html {
  el(
    Button,
    attrs=[
      Class(class_name),
      Type("button"),
      AriaLabel(label),
      Title(label),
      ..attrs,
    ],
    [icon(symbol, theme~)],
  )
}

///|
fn brand() -> Html {
  div("brand", [
    Void(Img, [Src("/mark.webp"), Alt(""), Width("36"), Height("36")]),
    Text("OpenLepus OS"),
  ])
}

///|
fn header(lang : @model.Locale, scope : String) -> Html {
  el(Header, [
    div("wrap row", [
      brand(),
      div("actions", [
        el(Span, attrs=[Class("local")], [icon("shield-check"), Text(scope)]),
        el(Span, attrs=[Class("divider")], []),
        el(
          Button,
          attrs=[
            Id("language"),
            Class("icon-btn"),
            Type("button"),
            AriaLabel(lang.text("switch_language")),
            Title(lang.text("switch_language")),
          ],
          [Text(lang.text("language"))],
        ),
        icon_button("contrast", lang.text("theme"), theme=true, [
          Id("theme"),
          AriaPressed(false),
        ]),
        icon_button("circle-question-mark", lang.text("help"), [
          Commandfor("help"),
          Command("show-modal"),
        ]),
      ]),
    ]),
  ])
}

///|
fn card(
  name : String,
  title : String,
  symbol : String,
  tools~ : Array[Html] = [],
  body : Array[Html],
) -> Html {
  let id = name + "-title"
  let heading = el(H2, attrs=[Id(id)], [icon(symbol), Text(title)])
  let top = if tools.is_empty() {
    heading
  } else {
    div("row", [heading, ..tools])
  }
  el(Section, attrs=[Class("card " + name), AriaLabelledby(id)], [top, ..body])
}

///|
fn device_card(lang : @model.Locale) -> Html {
  card("device", lang.text("device"), "server", [
    el(Div, attrs=[Class("product"), AriaHidden(true)], [
      Void(Img, [Class("gateway"), Src("/gateway.webp"), Alt("")]),
      Void(Img, [Class("emblem"), Src("/mark.webp"), Alt("")]),
    ]),
    el(Dl, [
      el(Dt, [Text(lang.text("hostname"))]),
      el(Dd, attrs=[Class("name")], [
        el(Span, attrs=[Id("hostname")], [Text("—")]),
        icon_button("copy", lang.text("copy"), [Id("copy"), Disabled]),
      ]),
      el(Dt, [Text(lang.text("uptime"))]),
      el(Dd, attrs=[Id("uptime")], [Text("—")]),
    ]),
    el(Span, attrs=[Id("notice"), Role("status")], []),
  ])
}

///|
fn gauge(lang : @model.Locale) -> Html {
  let circle : Array[Attr] = [Cx(60), Cy(60), R(54)]
  div("gauge", [
    el(Svg, attrs=[ViewBox("0 0 120 120"), AriaHidden(true)], [
      el(Circle, attrs=circle, []),
      el(
        Circle,
        attrs=[Id("bar"), ..circle, PathLength(100), StrokeDasharray("0 100")],
        [],
      ),
    ]),
    el(Strong, attrs=[Id("percent")], [Text("—")]),
    Text(lang.text("usage")),
  ])
}

///|
fn memory_card(lang : @model.Locale) -> Html {
  let metrics = [
    ("total", lang.text("total")),
    ("used", lang.text("used")),
    ("available", lang.text("available")),
  ]
  card(
    "memory",
    lang.text("memory"),
    "memory-stick",
    tools=[
      icon_button(
        "info",
        lang.text("memory_help"),
        [Popovertarget("calculation")],
        class_name="icon-btn tip",
      ),
      el(P, attrs=[Id("calculation"), Popover], [Text(lang.text("memory_info"))]),
    ],
    [
      div("allocation", [
        gauge(lang),
        el(
          Dl,
          metrics.map(metric => {
            el(Div, [
              el(Dt, [Text(metric.1)]),
              el(Dd, attrs=[Id(metric.0)], [Text("—")]),
            ])
          }),
        ),
      ]),
    ],
  )
}

///|
fn Dashboard::period_selector(self : Dashboard) -> Html {
  let lang = self.lang
  el(
    Div,
    attrs=[Class("period"), Role("group"), AriaLabel(lang.text("period"))],
    self.periods.map(seconds => {
      el(
        Button,
        attrs=[
          Id("range\{seconds}"),
          DataRange(seconds),
          AriaPressed(seconds == self.selected),
        ],
        [
          Text(
            lang.text("minutes", params={
              "minutes": (seconds / 60).to_string(),
            }),
          ),
        ],
      )
    }),
  )
}

///|
fn help_dialog(lang : @model.Locale, scope : String) -> Html {
  el(Dialog, attrs=[Id("help"), AriaLabelledby("help-title")], [
    div("row", [
      el(H2, attrs=[Id("help-title")], [Text(lang.text("help"))]),
      icon_button("x", lang.text("close"), [
        Commandfor("help"),
        Command("close"),
      ]),
    ]),
    el(H3, [Text(scope)]),
    el(P, [Text(lang.text("host_info"))]),
    el(H3, [Text(lang.text("interruptions"))]),
    el(P, [Text(lang.text("recovery_info"))]),
    el(H3, [Text(lang.text("trend"))]),
    el(P, [Text(lang.text("trend_info"))]),
  ])
}

///|
fn Dashboard::view(self : Dashboard) -> Html {
  let lang = self.lang
  el(Html, attrs=[Id("page"), Lang(lang.tag())], [
    el(Head, [
      Void(Meta, [Charset("utf-8")]),
      Void(Meta, [Name("load-error"), Content(lang.text("load_failed"))]),
      Void(Meta, [
        Name("viewport"),
        Content("width=device-width,initial-scale=1"),
      ]),
      Void(Meta, [Name("color-scheme"), Content("light dark")]),
      el(Title, [Text(lang.text("page_title"))]),
      Void(Link, [Rel("icon"), Href("/mark.webp"), Type("image/webp")]),
      Void(Link, [Rel("stylesheet"), Href("/style.css")]),
      el(Script, attrs=[Type("module"), Src("/bridge.js")], []),
    ]),
    el(Body, [
      header(lang, self.scope),
      el(Main, attrs=[Class("wrap")], [
        div("heading row", [
          el(Div, attrs=[Class("title"), Id("status"), DataState("loading")], [
            el(H1, [Text(lang.text("overview"))]),
            el(Span, attrs=[Id("feedback"), Role("status")], [
              Text(lang.text("loading")),
            ]),
          ]),
          el(Span, attrs=[Id("updated")], []),
        ]),
        div(
          "dashboard",
          [
            ..network_cards(lang),
            device_card(lang),
            memory_card(lang),
            trend_card(lang, self.period_selector()),
          ],
        ),
      ]),
      help_dialog(lang, self.scope),
    ]),
  ])
}

///|
fn dashboard_html(guest : Bool, lang~ : @model.Locale = ZhCN) -> String {
  let periods = @model.trend_windows_seconds()
  let page : Dashboard = {
    lang,
    scope: if @env.get_env_var("OPENLEPUS_ROLE") == Some("router") {
      lang.text("admin")
    } else if guest {
      lang.text("guest")
    } else {
      lang.text("host")
    },
    periods,
    selected: periods[0],
  }
  let out = StringBuilder()
  out.write_string("<!doctype html>")
  page.view().write(out)
  out.to_string()
}
