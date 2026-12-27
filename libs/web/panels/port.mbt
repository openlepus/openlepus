///|
pub fn port(
  name : @ui.Port,
) -> Array[@components.Field[@ui.Element, @model.PortStatus, Reading]] {
  [
    @components.field(Ip(name), p => Address(p.address), tag=Strong, attrs=[
      Dir("ltr"),
    ]),
    @components.field(Flow(name), p => Counters(p.rx, p.tx)),
  ]
}

///|
let port_style : @css.Style = @design.stack(6)

///|
pub fn port_card(
  lang : @ui.Locale,
  name : @ui.Port,
  heading~ : (String, String) -> Html,
  details~ : Array[Html],
) -> Html {
  let (title, initial, symbol) : (@ui.Message, @ui.Message, String) = match
    name {
    Wan => (Wan, Checking, "globe")
    Lan => (Lan, Local, "ethernet-port")
  }
  Element(
    Div,
    [Inline(@design.card), Inline(port_style)],
    [
      Element(Div, [Inline(@design.split_row)], [
        heading(lang.text(title), symbol),
        Element(Span, [Id(Link(name))], [Text(lang.text(initial))]),
      ]),
      ..port(name).map(field => field.node(placeholder="—")),
      ..details,
    ],
  )
}

///|
pub fn port_selector() -> @css.Selector {
  @css.selector(port_style)
}

///|
pub fn port_rules() -> @css.Stylesheet {
  let card = port_selector()
  [
    Include(port_style),
    Global(@css.class_name("network").child(card), [
      GridTemplateRows([Subgrid]),
      GridRow(Span(3)),
    ]),
    Global(card.adjacent(card), [
      BorderInlineStart([Px(1), Solid, Var(@design.c_border)]),
      PaddingInlineStart(Clamp(Px(16), Vw(2), Px(32))),
    ]),
    Global(card.child(@css.selector(@design.split_row)), @design.spread(6)),
    Global(card.descendant(@css.tag(H2)), [FontSize(Px(15))]),
  ]
}
